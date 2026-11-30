# frozen_string_literal: true

# Relay pull mode: endpoints Rails provides to a relay that cannot accept
# connections (design specifications/10, Pull mode), under
# /integrations/{plugin_id}/relay/v1. The relay presents its link's
# Rails-issued token; it sees only that link's destinations and deliveries.
class RelayPullController < ActionController::API
  LEASE = 120.seconds
  DESTINATION_FIELDS = %w[destination_id kind display_name container_name can_post problem limits options].freeze
  RESULT_FIELDS = %w[idempotency_key status delivered_at message_ids message_url error].freeze

  before_action :authenticate

  # PUT destinations/{id}: the relay reports a destination, which becomes
  # (or updates) a social account of the link's workspace.
  def destination
    body = json_body
    return error(422, "unknown_field", "Unknown fields: #{(body.keys - DESTINATION_FIELDS).join(', ')}") if (body.keys - DESTINATION_FIELDS).any?
    return error(422, "invalid_destination", "destination_id must match the URL") if body["destination_id"] && body["destination_id"] != params[:destination_id]

    registration = PluginAppRegistration.create_or_find_by!(plugin_id: @plugin.plugin_id, instance_host: "relay-pull") do |record|
      record.assign_attributes(credentials_source: "operator_config",
                               redirect_uri: "#{SignalCraft.settings.public_base_url}/integrations/#{@plugin.plugin_id}/callback")
    end
    account = SocialAccount.find_or_initialize_by(workspace_id: @token.workspace_id, plugin_app_registration: registration,
                                                  provider_account_id: params[:destination_id])
    name = [body["container_name"], body["display_name"]].compact.join(" · ").presence || params[:destination_id]
    account.assign_attributes(
      plugin_id: @plugin.plugin_id, display_name: name[0, 255], handle: body["display_name"], account_type: body["kind"],
      credentials: JSON.generate("mode" => "pull", "link_id" => @token.link_id, "destination_id" => params[:destination_id]),
      capabilities: { "can_post" => body["can_post"] != false, "problem" => body["problem"], "limits" => body["limits"] || {},
                      "options" => Array(body["options"]) },
      capabilities_fetched_at: Time.current, connection_status: "connected", connector: @token.creator
    )
    account.connected_at ||= Time.current
    account.save!
    render json: { destination_id: params[:destination_id], account_id: account.id }
  end

  # GET deliveries?limit=20: leases due deliveries for 120 seconds. Leases
  # that ran out first become unknown and are never handed out again.
  def deliveries
    expire_leases!
    limit = params.fetch(:limit, 20).to_i.clamp(1, 50)
    leased = RelayDelivery.transaction do
      due = RelayDelivery.lock("FOR UPDATE SKIP LOCKED").where(link_id: @token.link_id, mode: "pull", status: "due")
                         .order(:created_at).limit(limit).to_a
      due.each { |delivery| delivery.update!(status: "leased", lease_expires_at: Time.current + LEASE, updated_at: Time.current) }
      due
    end
    render json: { deliveries: leased.map { |delivery| body_for(delivery) } }
  end

  # POST deliveries/{key}/result: idempotent; a different result for a finished delivery is a conflict.
  def result
    delivery = find_delivery or return
    body = json_body
    return error(422, "unknown_field", "Unknown fields") if (body.keys - RESULT_FIELDS).any?
    return error(422, "invalid_status", "status must be delivered, failed or unknown") unless %w[delivered failed unknown].include?(body["status"])

    if %w[delivered failed unknown].include?(delivery.status)
      return render(json: delivery.result) if delivery.result&.slice(*body.keys) == body

      return error(409, "result_conflict", "A different result was already reported")
    end
    delivery.update!(status: body["status"], result: body.merge("idempotency_key" => delivery.idempotency_key),
                     lease_expires_at: nil, updated_at: Time.current)
    render json: delivery.result
  end

  # POST deliveries/{key}/extend: more time for a large upload.
  def extend_lease
    delivery = find_delivery or return
    return error(409, "not_leased", "The delivery is not leased") unless delivery.leased? && delivery.lease_expires_at > Time.current

    delivery.update!(lease_expires_at: Time.current + LEASE, updated_at: Time.current)
    render json: { lease_expires_at: delivery.lease_expires_at.utc.iso8601 }
  end

  private

  def authenticate
    @plugin = Plugin.find_by(plugin_id: params[:plugin_id])
    token = request.authorization.to_s.delete_prefix("Bearer ")
    @token = IntegrationToken.active.find_by(token_digest: IntegrationToken.digest(token), plugin_id: params[:plugin_id], purpose: "relay_pull") if token.present?
    return error(401, "invalid_authentication", "A valid link token is required") unless @plugin && @token

    @token.update_columns(last_used_at: Time.current)
  end

  def find_delivery
    delivery = RelayDelivery.find_by(link_id: @token.link_id, mode: "pull", idempotency_key: params[:idempotency_key])
    delivery || (error(404, "delivery_not_found", "Unknown delivery") && nil)
  end

  def expire_leases!
    RelayDelivery.where(link_id: @token.link_id, status: "leased").where("lease_expires_at <= ?", Time.current)
                 .update_all(status: "unknown", lease_expires_at: nil, updated_at: Time.current)
  end

  def body_for(delivery)
    attempt = delivery.publish_attempt
    context = Publishing::Context.new(attempt)
    addon = Publishing::Addons.publisher_for(@plugin)
    handles = Array(context.checkpoints.load&.fetch("media_handles", nil))
    body = addon.send(:delivery_body, context, Publishing::Snapshot.to_dto(attempt.snapshot), handles,
                      delivery.idempotency_key, delivery, context.credentials)
    body.merge(lease_expires_at: delivery.lease_expires_at.utc.iso8601)
  end

  def json_body
    @json_body ||= JSON.parse(request.raw_post.presence || "{}")
  rescue JSON::ParserError
    {}
  end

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
#   LEASE
#   DESTINATION_FIELDS
#   RESULT_FIELDS
#   destination               PUT destinations/{id}: the relay reports a destination, which becomes (or updates)
#                             a social account of the link's workspace.
#   deliveries                GET deliveries?limit=20: leases due deliveries for 120 seconds.
#   result                    POST deliveries/{key}/result: idempotent; a different result for a finished
#                             delivery is a conflict.
#   extend_lease              POST deliveries/{key}/extend: more time for a large upload.
#   (private)
#   authenticate
#   find_delivery
#   expire_leases!
#   body_for(delivery)
#   json_body
#   error(status, code, message)
