# frozen_string_literal: true

# Provider webhooks at /integrations/{plugin_id}/webhooks/{token} (design
# specifications/04). The token decides the destination; an unknown or
# inactive token gets 404 without the body being parsed. The addon verifies
# the signature over the raw bytes; events are deduplicated per store.
class WebhooksController < ActionController::API
  MAX_BODY = 256 * 1024

  def create
    endpoint = WebhookEndpoint.usable.find_by(token_digest: WebhookEndpoint.digest(params[:token].to_s), plugin_id: params[:plugin_id])
    return head(:not_found) unless endpoint&.store_account

    raw = request.body.read(MAX_BODY + 1).to_s
    return head(:content_too_large) if raw.bytesize > MAX_BODY

    store = endpoint.store_account
    addon = Publishing::Addons.commerce_for(store.plugin)
    return head(:service_unavailable) unless addon.respond_to?(:verify_webhook)

    event = addon.verify_webhook(raw_body: raw, headers: provider_headers, webhook_secret: endpoint.webhook_secret, now: Time.current)
    return head(:unauthorized) unless event.is_a?(SignalCraft::SocialPublisher::VerifiedOrderEvent)

    record = WebhookEvent.create_or_find_by!(store_account_id: store.id, provider_event_id: event.provider_event_id.to_s) do |row|
      row.assign_attributes(webhook_endpoint: endpoint, outcome: "queued")
    end
    return head(:ok) if record.processed_at # a repeat delivery

    if event.order
      Stores::Importer.new(store).upsert_order(event.order)
      record.update!(processed_at: Time.current)
    else
      record.update!(outcome: "ignored", processed_at: Time.current)
    end
    head :ok
  end

  private

  def provider_headers
    request.headers.env.select { |key, _| key.start_with?("HTTP_") }
           .to_h { |key, value| [key.delete_prefix("HTTP_").downcase.tr("_", "-"), value] }
  end
end

#
# ============================================================================
# GLOSSARY: WebhooksController
# ============================================================================
#
# WebhooksController (this file)
#   MAX_BODY
#   create
#   (private)
#   provider_headers
