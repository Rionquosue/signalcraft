# frozen_string_literal: true

# Relay pull mode: endpoints Rails provides to a relay that cannot accept
# connections (design specifications/10, Pull mode), under
# /integrations/{plugin_id}/relay/v1. Checks the request's shape and answers;
# the work is in Publishing::RelayPull.
class RelayPullController < ActionController::API
  DESTINATION_FIELDS = %w[destination_id kind display_name container_name can_post problem limits options].freeze
  RESULT_FIELDS = %w[idempotency_key status delivered_at message_ids message_url error].freeze

  before_action :authenticate
  rescue_from Publishing::RelayPull::Refused, with: :refused

  # PUT destinations/{id}: the relay reports a destination.
  def destination
    body = json_body
    return error(422, "unknown_field", "Unknown fields: #{(body.keys - DESTINATION_FIELDS).join(', ')}") if (body.keys - DESTINATION_FIELDS).any?
    return error(422, "invalid_destination", "destination_id must match the URL") if body["destination_id"] && body["destination_id"] != params[:destination_id]

    account = @pull.register_destination(params[:destination_id], body)
    render json: { destination_id: params[:destination_id], account_id: account.id }
  end

  # GET deliveries?limit=20: leases due deliveries.
  # GET deliveries?limit=20&wait=25: waits up to 25 seconds when nothing is due (11-8).
  def deliveries
    render json: { deliveries: @pull.wait_and_lease(params.fetch(:limit, 20), wait: params.fetch(:wait, 25)) }
  rescue Publishing::RelayPull::Busy
    response.headers["Retry-After"] = "5"
    render json: { deliveries: [] }
  end

  # POST deliveries/{key}/result: idempotent; a different result for a finished delivery is a conflict.
  def result
    delivery = @pull.delivery(params[:idempotency_key])
    body = json_body
    return error(422, "unknown_field", "Unknown fields") if (body.keys - RESULT_FIELDS).any?

    render json: @pull.report_result(delivery, body)
  end

  # POST deliveries/{key}/extend: more time for a large upload.
  def extend_lease
    expires = @pull.extend_lease(@pull.delivery(params[:idempotency_key]))
    render json: { lease_expires_at: expires.utc.iso8601 }
  end

  private

  def authenticate
    @pull = Publishing::RelayPull.authenticate(params[:plugin_id], request.authorization.to_s.delete_prefix("Bearer "))
    error(401, "invalid_authentication", "A valid link token is required") unless @pull
  end

  def json_body
    @json_body ||= JSON.parse(request.raw_post.presence || "{}")
  rescue JSON::ParserError
    {}
  end

  def refused(refusal) = error(refusal.status, refusal.code, refusal.message)

  def error(status, code, message)
    render json: { error: { code: code, message: message, retryable: false, delivery_state: "not_submitted" } }, status: status
  end
end

#
# ============================================================================
# GLOSSARY: RelayPullController
# ============================================================================
#
# RelayPullController (this file)
#   DESTINATION_FIELDS
#   RESULT_FIELDS
#   destination               PUT destinations/{id}: the relay reports a destination.
#   deliveries                GET deliveries?limit=20: leases due deliveries.
#   result                    POST deliveries/{key}/result: idempotent; a different result for a finished
#                             delivery is a conflict.
#   extend_lease              POST deliveries/{key}/extend: more time for a large upload.
#   (private)
#   authenticate
#   json_body
#   refused(refusal)
#   error(status, code, message)
