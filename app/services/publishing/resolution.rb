# frozen_string_literal: true

module Publishing
  # What a publisher can do about a publication whose outcome is unknown
  # (design specifications/05, Status language: Check status / Open account /
  # Resolve; 02, Publishing state and delivery). Nothing here resends on its
  # own: asking the platform again is a reconcile, and a new attempt needs
  # the person to say they checked and accept the risk of a duplicate.
  module Resolution
    class NotUnconfirmed < StandardError
      def initialize = super("This publication is no longer waiting to be confirmed.")
    end

    class Invalid < StandardError; end

    # Who holds the claim while the check runs.
    CHECK_OWNER = "status-check"

    module_function

    def unconfirmed?(target) = target.needs_attention? && target.attention_publication_unconfirmed?

    # Whether the platform can be asked again: an attempt exists and the
    # addon reconciles.
    def checkable?(target)
      unconfirmed?(target) && latest_attempt(target).present? &&
        Addons.publisher_for(target.social_account.plugin).respond_to?(:reconcile)
    rescue StandardError
      false
    end

    # "Check status": asks the addon again under a fresh claim, in the
    # background. A confirmed post becomes Published, a definite "not
    # posted" retries under the same intent, and anything else stays
    # Publication unconfirmed.
    def check_status!(target, by:, now: Time.current)
      attempt, token = PostTarget.transaction do
        target.lock!
        raise NotUnconfirmed unless unconfirmed?(target) && target.claim_owner.nil?

        attempt = latest_attempt(target)
        raise Invalid, "There is no earlier attempt to ask about." unless attempt

        target.update!(state: "awaiting_provider", attention_reason: nil, next_poll_at: now,
                       fencing_token: target.fencing_token + 1, claim_owner: CHECK_OWNER,
                       claim_expires_at: now + Claimer::LEASE)
        audit!(target, by, "post_target.status_checked")
        [attempt, target.fencing_token]
      end
      ReconcileAttemptJob.perform_later(attempt.id, token)
    end

    # "It was published": the person found it on the platform. `remote_url`
    # is optional; without a post ID there are no metrics.
    def mark_published!(target, by:, remote_url: nil, now: Time.current)
      url = clean_url(remote_url)
      PostTarget.transaction do
        target.lock!
        raise NotUnconfirmed unless unconfirmed?(target)

        attempt = latest_attempt(target)
        attempt&.update!(state: "published", delivery_state: "submitted", finished_at: attempt.finished_at || now,
                         remote_url: url || attempt.remote_url)
        published_at = attempt&.submission_started_at || attempt&.started_at || now
        target.update!(state: "published", attention_reason: nil, published_at: published_at,
                       remote_url: url || target.remote_url, next_poll_at: nil, updater: by)
        PublishedFingerprint.record!(attempt) if attempt && !PublishedFingerprint.exists?(attempt.id)
        finish!(target)
        audit!(target, by, "post_target.marked_published", url ? { remote_url: url } : nil)
      end
      target
    end

    # "I verified it was not published". With `publish_again` (and the
    # duplicate-risk confirmation) a new intent publishes it now; otherwise
    # it ends as Failed.
    def mark_not_published!(target, by:, publish_again: false, duplicate_risk_accepted: false, now: Time.current)
      if publish_again && !duplicate_risk_accepted
        raise Invalid, "Confirm that you checked the platform and accept that it could appear twice."
      end

      PostTarget.transaction do
        target.lock!
        raise NotUnconfirmed unless unconfirmed?(target)

        latest_attempt(target)&.update!(state: "not_published", finished_at: now)
        finish!(target)
        if publish_again
          target.publish_intents.create!(target_revision: target.revision, state: "open", kind: "manual_retry",
                                         created_by: by.id)
          target.update!(state: "scheduled", attention_reason: nil, mode: "now", due_at: now,
                         **PostTarget::NO_FIXED_TIME, updater: by)
          OutboxEvent.announce!("post_target.publish_requested", subject: target, workspace: target.workspace,
                                                                 payload: { mode: "now", manual_retry: true })
        else
          target.update!(state: "failed", attention_reason: nil, updater: by)
        end
        audit!(target, by, "post_target.marked_not_published", { publish_again: publish_again })
      end
      DispatchJob.perform_later if publish_again
      target
    end

    def latest_attempt(target) = target.publish_attempts.order(:fencing_token).last

    # The decision this attempt belonged to is over; the target leaves the queue.
    def finish!(target)
      target.publish_intents.state_open.each(&:close!)
      QueueEntry.where(post_target_id: target.id).delete_all
    end

    def clean_url(value)
      value = value.to_s.strip
      return nil if value.empty?

      uri = URI.parse(value)
      valid = uri.is_a?(URI::HTTP) && uri.host.present? && value.length <= 2048
      raise Invalid, "Paste the post's full address, starting with https://." unless valid

      value
    rescue URI::InvalidURIError
      raise Invalid, "Paste the post's full address, starting with https://."
    end

    def audit!(target, by, action, details = nil)
      AuditEvent.record!(action: action, actor: by, workspace: target.workspace, subject: target, details: details)
    end
  end
end

#
# ============================================================================
# GLOSSARY: Publishing::Resolution
# ============================================================================
#
# Publishing::Resolution (this file)
#   NotUnconfirmed            Raised when the publication is no longer waiting to be confirmed.
#   Invalid                   Raised for input the person must correct; the message is shown.
#   CHECK_OWNER               Who holds the claim while the check runs.
#   unconfirmed?(target)
#   checkable?(target)        Whether the platform can be asked again.
#   check_status!(target, by:, now:)  Asks the addon again under a fresh claim, in the background.
#   mark_published!(target, by:, remote_url:, now:)  The person found it on the platform.
#   mark_not_published!(target, by:, publish_again:, duplicate_risk_accepted:, now:)  "I verified it was not
#                             published"; optionally publishes it again under a new intent.
#   latest_attempt(target)
#   finish!(target)           Closes open intents and leaves the queue.
#   clean_url(value)
#   audit!(target, by, action, details)
