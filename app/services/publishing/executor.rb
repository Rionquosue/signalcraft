# frozen_string_literal: true

module Publishing
  # Sends one claimed attempt through its addon and records the outcome
  # (design specifications/02, Publishing state and delivery; 04, Result
  # mapping to target state and Normalized errors).
  #
  # 1. Short transaction: recheck the claim (fencing token, state), pause,
  #    revision and readiness; mark the attempt submitting. Before the call
  #    the delivery state is "unknown", so a crash mid-call is reconciled
  #    rather than resent.
  # 2. Call the addon with no database locks or transaction held.
  # 3. Record the result with fenced updates (Results).
  class Executor
    SP = SignalCraft::SocialPublisher

    attr_reader :attempt

    def initialize(attempt, now: Time.current)
      @attempt = attempt
      @now = now
    end

    # Returns a symbol describing what happened, for logs and tests.
    def run
      handles = prepare_media
      return handles if handles.is_a?(Symbol)
      return :blocked unless reserve_budget
      unless begin_submission!
        Budget.release!(attempt.reload, now: @now)
        return :stale
      end

      outcome = call_addon(handles)
      settle_budget(outcome)
      record(outcome)
    rescue Results::Superseded => e
      Rails.logger.warn("[publishing] #{e.message}")
      :superseded
    end

    private

    def token
      attempt.fencing_token
    end

    def begin_submission!
      PostTarget.transaction do
        queue = ChannelQueue.lock("FOR SHARE").find_by(social_account_id: attempt.post_target.social_account_id)
        target = PostTarget.lock.find(attempt.post_target_id)
        attempt.reload
        next false unless target.fencing_token == token && target.claim_owner && target.preparing? &&
                          attempt.state_claimed?

        if queue&.paused? || target.revision != attempt.snapshot["revision"]
          # Not sent: give the target back to the scheduler unchanged.
          attempt.update!(state: "abandoned", finished_at: @now)
          Results.fenced!(target.id, token, @now, state: "scheduled")
          next false
        end

        if (reason = Readiness.blocked_reason(target))
          Results.blocked!(attempt, token, reason, now: @now)
          next false
        end

        attempt.update!(state: "submitting", delivery_state: "unknown", submission_started_at: @now)
        target.update!(state: "publishing")
        true
      end
    end

    # Uploads or reuses the media before anything is sent (04). Returns the
    # handles, or a symbol when the attempt ended here: waiting for a variant
    # or a provider upload (not counted as a retry), or blocked.
    def prepare_media
      return [] if Array(attempt.snapshot["media"]).empty?

      publisher = Addons.publisher_for(attempt.plugin)
      return [] unless publisher # call_addon reports the missing addon

      result = MediaPreparation.new(attempt, addon: publisher, context: Context.new(attempt), now: @now).run
      case result.status
      when :ready then result.handles
      when :waiting
        Results.media_wait!(attempt, token, retry_at: result.wait_until, now: @now)
        :preparing_media
      else
        Results.blocked!(attempt, token, result.reason, error: SP::ValidationError.new(result.message), now: @now)
        :blocked
      end
    rescue SP::Error => e
      record_error(e)
    end

    # Paid providers reserve the estimated cost before anything is sent (02,
    # Retries and rate limits). False when the attempt was blocked instead.
    def reserve_budget
      publisher = Addons.publisher_for(attempt.plugin)
      return true unless publisher && Budget.paid?(publisher)

      estimate = publisher.estimate_cost(context: Context.new(attempt), target: Snapshot.to_dto(attempt.snapshot)).to_i
      return true if Budget.reserve!(attempt, estimate, now: @now)

      message = Budget.limit_micros(attempt.plugin_id) ? "This month's budget for this provider is used up." : "No monthly budget is set for this paid provider."
      Results.blocked!(attempt, token, "budget_exhausted", error: SP::ValidationError.new(message), now: @now)
      false
    end

    # Spent unless the addon knows nothing reached the provider.
    def settle_budget(outcome)
      return if attempt.reload.cost_reserved_micros.zero?

      if outcome.is_a?(SP::Error) && outcome.delivery_state == "not_submitted"
        Budget.release!(attempt, now: @now)
      else
        Budget.commit!(attempt, now: @now)
      end
    end

    def call_addon(media_handles = [])
      publisher = Addons.publisher_for(attempt.plugin)
      return SP::UnknownOutcome.new("The addon is no longer available") unless publisher

      if Accounts::CredentialRefresh.due?(attempt.post_target.social_account, now: @now) && (error = refresh_credentials)
        return error
      end

      context = Context.new(attempt)
      publisher.publish(context: context, target: Snapshot.to_dto(attempt.snapshot), media_handles: media_handles,
                        idempotency_key: attempt.publish_intent.idempotency_key,
                        checkpoint: context.checkpoints.load)
    rescue StandardError => e
      e
    end

    def record(outcome)
      case outcome
      when SP::PublishResult then record_result(outcome)
      when SP::Error then record_error(outcome)
      else
        # An unexpected exception or return value: the request may have been
        # sent, so treat the outcome as unknown.
        Results.unknown!(attempt, token, error: outcome.is_a?(Exception) ? outcome : nil, now: @now)
        :unknown
      end
    end

    def record_result(result)
      case result.status
      when "published"
        Results.published!(attempt, token, remote_post_id: result.remote_post_id, remote_url: result.remote_url,
                                           published_at: result.published_at, receipt: result.receipt, now: @now)
        :published
      when "pending"
        Results.pending!(attempt, token, next_poll_at: result.next_poll_at, receipt: result.receipt, now: @now)
        :pending
      else
        Results.unknown!(attempt, token, receipt: result.receipt, now: @now)
        :unknown
      end
    end

    def record_error(error)
      case error
      when SP::ValidationError, SP::UnsupportedCapability
        Results.blocked!(attempt, token, "validation_failed", error: error, now: @now)
        :blocked
      when SP::AuthenticationExpired
        # Renew the sign-in under the account lease, then try again shortly.
        refresh_error = refresh_credentials
        refresh_error ? record_error(refresh_error) : retry_if_not_submitted(error, retry_at: @now + 5.seconds)
      when SP::ReauthorizationRequired
        attempt.post_target.social_account.update!(connection_status: "reauthorization_required")
        Results.blocked!(attempt, token, "reauthorization_required", error: error, now: @now)
        :blocked
      when SP::RateLimited
        if error.retry_at
          ProviderThrottle.record!(attempt.post_target.social_account, scope: error.scope, retry_at: error.retry_at,
                                                                       now: @now)
        end
        retry_if_not_submitted(error, retry_at: error.retry_at)
      when SP::TransientFailure
        retry_if_not_submitted(error)
      when SP::PermanentFailure
        Results.failed!(attempt, token, error: error, now: @now)
        :failed
      when SP::UnsupportedCheckpointVersion
        Results.needs_attention!(attempt, token, "unsupported_checkpoint_version", error: error, now: @now)
        :needs_attention
      when SP::UnknownOutcome
        Results.unknown!(attempt, token, receipt: error.receipt, error: error, now: @now)
        :unknown
      else
        Results.unknown!(attempt, token, error: error, now: @now)
        :unknown
      end
    end

# Refreshes the account's credentials (02, Credential refresh). Nil on
# success, otherwise the error to record; nothing was sent either way.
def refresh_credentials
  Accounts::CredentialRefresh.new(attempt.post_target.social_account, now: @now).run
  nil
rescue SP::ReauthorizationRequired => e
  e
rescue Accounts::CredentialRefresh::Busy, Accounts::CredentialRefresh::Lost, SP::Error,
       SignalCraft::HttpClient::Error => e
  SP::TransientFailure.new("The sign-in could not be renewed yet: #{e.class.name.demodulize}",
                           delivery_state: "not_submitted", retry_at: @now + 30.seconds)
end

# Retry only when the addon knows nothing reached the provider.
    def retry_if_not_submitted(error, retry_at: nil)
      if error.delivery_state == "not_submitted"
        Results.retry_or_fail!(attempt, token, error: error, retry_at: retry_at, now: @now)
        :retry
      else
        Results.unknown!(attempt, token, error: error, now: @now)
        :unknown
      end
    end
  end
end

#
# ============================================================================
# GLOSSARY: Publishing
# ============================================================================
#
# executor.rb (this file)
#   retry_if_not_submitted(error, retry_at: nil)  Retry only when the addon knows nothing reached the provider.
#
# Publishing
#   refresh_credentials       Refreshes the account's credentials (02, Credential refresh).
#
# Publishing::Executor
#   SP
#   attempt (readers)
#   initialize(attempt, now: Time.current)
#   run                       Returns a symbol describing what happened, for logs and tests.
#   (private)
#   token
#   begin_submission!
#   prepare_media             Uploads or reuses the media before anything is sent (04).
#   reserve_budget            Paid providers reserve the estimated cost before anything is sent (02, Retries and
#                             rate limits).
#   settle_budget(outcome)    Spent unless the addon knows nothing reached the provider.
#   call_addon(media_handles = [])
#   record(outcome)
#   record_result(result)
#   record_error(error)
