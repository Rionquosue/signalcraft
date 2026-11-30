# frozen_string_literal: true

require "json"
require "securerandom"
require "time"

module SignalCraft
  # The shared Rails side of the relay bot protocol (design specifications/10),
  # push mode: the worker calls the relay's HTTPS API. Discord (02-9) and
  # Telegram (02-10) subclass it and add their destination options.
  #
  # Loaded before Bundler requires the addon gems; the host's models are
  # used only inside methods, at run time.
  class RelayAddon
    SP = SocialPublisher
    POLL = 5

    # Options this addon may send, mapped from its workspace settings.
    # Subclasses override; only options the destination lists are sent.
    def delivery_options(settings) = {}

    # --- Connecting ----------------------------------------------------------------

    def credential_form(context:)
      [
        SP::CredentialField.new(key: "relay_url", label: "Relay URL", type: "string", required: true,
                                help: "For example https://yagpdb.example.org/relay/v1. The host must be allowlisted by the operator."),
        SP::CredentialField.new(key: "destination_id", label: "Destination ID", type: "string", required: true),
        SP::CredentialField.new(key: "relay_token", label: "Relay token", type: "secret", required: true,
                                help: "Shown once by the relay when you added this destination.")
      ]
    end

    def exchange_authorization(context:, callback_payload:, callback_url:, pkce_verifier:)
      credentials = { "mode" => "push", "relay_url" => callback_payload["relay_url"].to_s.strip.chomp("/"),
                      "destination_id" => callback_payload["destination_id"].to_s.strip,
                      "relay_token" => callback_payload["relay_token"].to_s.strip, "link_id" => SecureRandom.uuid }
      unless credentials["relay_url"].match?(%r{\Ahttps?://}) && credentials["destination_id"].match?(/\A[\w.-]{1,128}\z/)
        raise SP::ValidationError, "Enter the relay URL and destination ID exactly as the relay shows them."
      end

      destination = destination(context.http, credentials)
      credentials["destination"] = destination.slice("kind", "display_name", "container_name")
      SP::CredentialSet.new(credentials: credentials, expires_at: nil, scopes: [])
    rescue SP::AuthenticationExpired, SP::ReauthorizationRequired, SP::PermanentFailure
      raise SP::ReauthorizationRequired, "The relay did not accept that destination and token."
    end

    def account_identity(context:, credentials:)
      destination = credentials.fetch("destination", {})
      name = [destination["container_name"], destination["display_name"]].compact.join(" · ")
      SP::AccountIdentity.new(provider_account_id: credentials["destination_id"], display_name: name.presence || credentials["destination_id"],
                              handle: destination["display_name"], account_type: destination["kind"])
    end

    # The destination's limits and options (refreshed when connecting).
    def capabilities(context:)
      destination = destination(context.http, context.credentials)
      { "can_post" => destination["can_post"] != false, "problem" => destination["problem"],
        "limits" => destination.fetch("limits", {}), "options" => Array(destination["options"]) }
    end

    # --- Publishing ----------------------------------------------------------------

    def validate(context:, target:)
      limits = limits(context)
      max_text = limits["max_text_chars"]
      raise SP::ValidationError, "This destination allows #{max_text} characters." if max_text && target.text.to_s.length > max_text
      max_media = limits["max_attachments"]
      raise SP::ValidationError, "This destination allows #{max_media} attachments." if max_media && target.media.size > max_media

      true
    end

    # A copy that fits the destination's reported types and size (10, How
    # Rails maps the protocol).
    def media_variant(context:, media:)
      limits = limits(context)
      types = Array(limits["media_types"])
      max = limits["max_attachment_bytes"]
      return nil if (types.empty? || types.include?(media.content_type)) && (max.nil? || media.byte_size <= max)

      case media.media_kind
      when "image"
        width, height = within(media.width.to_i, media.height.to_i, 2048)
        { operation: "resize", output_format: "jpg", variant_key: "relay-#{width}x#{height}-q85",
          parameters: { "width" => width, "height" => height, "fit" => "contain", "jpeg_quality" => 85 } }
      when "video"
        width, height = within(media.width.to_i, media.height.to_i, 1280).map { |side| side - (side % 2) }
        { operation: "transcode", output_format: "mp4", variant_key: "relay-mp4-#{width}x#{height}",
          parameters: { "width" => width, "height" => height, "fit" => "contain", "quality" => 30 } }
      else
        raise SP::ValidationError, "This destination does not take #{media.content_type} files."
      end
    end

    # Media is fetched by the relay from Rails; nothing is uploaded here.
    def prepare_media(context:, media:, checkpoint:)
      SP::MediaResult.ready({ "asset_id" => media.asset_id })
    end

    def publish(context:, target:, media_handles:, idempotency_key:, checkpoint:)
      validate(context: context, target: target)
      credentials = context.credentials
      raise SP::ReauthorizationRequired, problem_message(context) unless (context.social_account.capabilities || {}).fetch("can_post", true)
      return publish_pull(context, media_handles, idempotency_key) if credentials["mode"] == "pull"

      delivery = ::RelayDelivery.find_or_create_by!(idempotency_key: idempotency_key) do |record|
        record.assign_attributes(publish_attempt: context.attempt, social_account: context.social_account,
                                 link_id: credentials["link_id"], mode: "push", status: "queued")
      end
      body = delivery_body(context, target, media_handles, idempotency_key, delivery, credentials)
      receipt = SP::PublishReceipt.new(submission_started_at: Time.now.utc, idempotency_key: idempotency_key)
      code, data = call(context.http, credentials, :post, "/deliveries", json: body, sent: true, receipt: receipt)
      return SP::PublishResult.pending(next_poll_at: Time.now.utc + POLL, receipt: receipt) if code == 202

      result(data, delivery, receipt, SP::PublishResult)
    end

    def reconcile(context:, receipt:)
      credentials = context.credentials
      delivery = ::RelayDelivery.find_by(idempotency_key: receipt.idempotency_key)
      return reconcile_pull(delivery, receipt) if credentials["mode"] == "pull"

      _code, data = call(context.http, credentials, :get, "/deliveries/#{receipt.idempotency_key}")
      result(data, delivery, receipt, SP::ReconcileResult)
    end

    private

    def limits(context) = (context.social_account.capabilities || {}).fetch("limits", {})

    def problem_message(context)
      problem = (context.social_account.capabilities || {})["problem"]
      "The relay can't post to this destination#{" (#{problem})" if problem}. Fix it in the relay, then reconnect."
    end

    # Pull mode (10): the delivery becomes due and the relay collects it on its
    # next poll; the body is built then, so media URLs are fresh. The prepared
    # media handles are kept in the attempt's checkpoint for that.
    def publish_pull(context, media_handles, idempotency_key)
      context.checkpoints.save!({ "media_handles" => media_handles })
      ::RelayDelivery.find_or_create_by!(idempotency_key: idempotency_key) do |record|
        record.assign_attributes(publish_attempt: context.attempt, social_account: context.social_account,
                                 link_id: context.credentials["link_id"], mode: "pull", status: "due")
      end
      SP::PublishResult.pending(next_poll_at: Time.now.utc + POLL,
                                receipt: SP::PublishReceipt.new(submission_started_at: Time.now.utc, idempotency_key: idempotency_key))
    end

    # Reads what the relay reported; a lease that ran out is unknown (10).
    def reconcile_pull(delivery, receipt)
      return SP::ReconcileResult.new(status: "unknown", receipt: receipt) unless delivery
      return SP::ReconcileResult.new(status: "pending", receipt: receipt, next_poll_at: Time.now.utc + POLL) if %w[due leased queued sending].include?(delivery.status)

      result(delivery.result || { "status" => delivery.status }, delivery, receipt, SP::ReconcileResult)
    end

    def delivery_body(context, target, media_handles, key, delivery, credentials)
      allowed = Array((context.social_account.capabilities || {})["options"])
      media = media_handles.map do |item|
        asset = ::MediaAsset.find(item["handle"]["asset_id"])
        url, expires = ::RelayMediaGrant.issue!(delivery, asset)
        { position: item["position"], content_type: asset.content_type, byte_size: asset.byte_size,
          sha256: asset.sha256.unpack1("H*"), alt_text: item["alt_text"], filename: "media-#{item['position'].to_i + 1}#{extension(asset)}",
          fetch_url: url, fetch_expires_at: expires.utc.iso8601 }
      end
      { idempotency_key: key, destination_id: credentials["destination_id"], text: target.text.to_s, text_format: "plain",
        media: media, options: delivery_options(context.settings).select { |name, _| allowed.include?(name.to_s) },
        scheduled_for: Time.now.utc.iso8601, target_ref: target.target_id }
    end

    def extension(asset)
      { "image/jpeg" => ".jpg", "image/png" => ".png", "image/gif" => ".gif", "image/webp" => ".webp",
        "video/mp4" => ".mp4", "video/webm" => ".webm" }.fetch(asset.content_type, "")
    end

    # Maps a delivery resource (10, GET /deliveries/{key}).
    def result(data, delivery, receipt, kind)
      status = data["status"].to_s
      delivery&.update!(status: status, result: data, updated_at: Time.now.utc) if %w[queued sending delivered failed unknown].include?(status)
      case status
      when "delivered"
        kind.new(status: "published", remote_post_id: Array(data["message_ids"]).first, remote_url: data["message_url"],
                 published_at: (Time.parse(data["delivered_at"].to_s) rescue Time.now.utc), receipt: receipt)
      when "queued", "sending"
        kind.new(status: "pending", receipt: receipt, next_poll_at: Time.now.utc + POLL)
      when "failed"
        error = data["error"] || {}
        raise relay_error(error) if kind == SP::PublishResult
        return SP::ReconcileResult.new(status: "definitively_not_published", receipt: receipt) if error["delivery_state"] == "not_submitted"

        SP::ReconcileResult.new(status: "unknown", receipt: receipt)
      else
        kind.new(status: "unknown", receipt: receipt)
      end
    end

    def destination(http, credentials)
      _code, data = call(http, credentials, :get, "/destinations/#{credentials['destination_id']}")
      data
    end

    # [status, data]. Relay errors use one shape (10, Common rules).
    def call(http, credentials, verb, path, json: nil, sent: false, receipt: nil)
      options = { headers: { "Authorization" => "Bearer #{credentials['relay_token']}" } }
      options[:json] = json if json
      response = http.public_send(verb, "#{credentials['relay_url']}#{path}", **options)
      data = JSON.parse(response.body.to_s.empty? ? "{}" : response.body)
      return [response.status, data] if response.success?

      raise relay_error(data["error"] || {}, status: response.status, retry_after: response.headers["retry-after"])
    rescue JSON::ParserError
      raise SP::TransientFailure.new("The relay returned an unreadable answer.", delivery_state: sent ? "unknown" : "not_submitted")
    rescue HttpClient::ConnectionFailed
      raise SP::TransientFailure.new("The relay could not be reached.", delivery_state: "not_submitted")
    rescue HttpClient::BlockedDestination => e
      raise SP::PermanentFailure.new("The relay address is not allowed: #{e.message}", delivery_state: "not_submitted")
    rescue HttpClient::Error
      # The relay deduplicates by idempotency key, so the post is retried safely.
      raise SP::TransientFailure.new("The connection to the relay was lost.", delivery_state: "not_submitted")
    end

    def relay_error(error, status: nil, retry_after: nil)
      code = error["code"].to_s
      message = error["message"].to_s[0, 300].then { |m| m.empty? ? "The relay refused the delivery (#{code})." : m }
      state = SP::DELIVERY_STATES.include?(error["delivery_state"]) ? error["delivery_state"] : "not_submitted"
      case status
      when 401, 403, 404
        SP::ReauthorizationRequired.new(message, provider_code: code, delivery_state: "not_submitted")
      when 429, 503
        SP::RateLimited.new(message, scope: "account", provider_code: code, delivery_state: "not_submitted",
                                     retry_at: Time.now.utc + [retry_after.to_i, POLL].max)
      when 409, 422 then SP::ValidationError.new(message, provider_code: code)
      else
        if error["retryable"] && state == "not_submitted"
          SP::TransientFailure.new(message, provider_code: code, delivery_state: state)
        elsif state == "not_submitted"
          SP::PermanentFailure.new(message, provider_code: code, delivery_state: state)
        else
          SP::UnknownOutcome.new(message, provider_code: code, delivery_state: state)
        end
      end
    end

    def within(width, height, side)
      return [side, side] if width <= 0 || height <= 0

      factor = [side.fdiv([width, height].max), 1.0].min
      [[(width * factor).floor, 16].max, [(height * factor).floor, 16].max]
    end
  end
end

#
# ============================================================================
# GLOSSARY: SignalCraft::RelayAddon
# ============================================================================
#
# SignalCraft::RelayAddon (this file)
#   SP
#   POLL
#   delivery_options(settings)  Options this addon may send, mapped from its workspace settings.
#   credential_form(context:)
#   exchange_authorization(context:, callback_payload:, callback_url:, pkce_verifier:)
#   account_identity(context:, credentials:)
#   capabilities(context:)    The destination's limits and options (refreshed when connecting).
#   validate(context:, target:)
#   media_variant(context:, media:)  A copy that fits the destination's reported types and size (10, How Rails
#                             maps the protocol).
#   prepare_media(context:, media:, checkpoint:)  Media is fetched by the relay from Rails; nothing is uploaded
#                             here.
#   publish(context:, target:, media_handles:, idempotency_key:, checkpoint:)
#   reconcile(context:, receipt:)
#   (private)
#   limits(context)
#   problem_message(context)
#   publish_pull(context, media_handles, idempotency_key)  Pull mode (10): the delivery becomes due and the
#                             relay collects it on its next poll; the body is built then, so media URLs are
#                             fresh.
#   reconcile_pull(delivery, receipt)  Reads what the relay reported; a lease that ran out is unknown (10).
#   delivery_body(context, target, media_handles, key, delivery, credentials)
#   extension(asset)
#   result(data, delivery, receipt, kind)  Maps a delivery resource (10, GET /deliveries/{key}).
#   destination(http, credentials)
#   call(http, credentials, verb, path, json:, sent:, receipt:)  [status, data].
#   relay_error(error, status: nil, retry_after: nil)
#   within(width, height, side)
