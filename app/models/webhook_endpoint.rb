# frozen_string_literal: true

# A webhook URL issued to one account, store or app registration (design
# specifications/04, OAuth, webhooks and lifecycle). Only the token's digest
# is stored; the signing secret is encrypted.
class WebhookEndpoint < ApplicationRecord
  include DigestedToken

  belongs_to :plugin
  belongs_to :store_account, optional: true
  belongs_to :social_account, optional: true
  has_many :webhook_events, dependent: :delete_all

  string_enum :state, %w[active rotating revoked]
  encrypts :webhook_secret

  scope :usable, -> { where(state: "active").or(where(state: "rotating").where("rotation_ends_at > ?", Time.current)) }

  # Returns [endpoint, token, secret]; the token and secret are shown once.
  def self.issue!(plugin_id:, store_account: nil, social_account: nil)
    token = generate_token
    secret = SecureRandom.hex(32)
    endpoint = create!(plugin_id: plugin_id, store_account: store_account, social_account: social_account,
                       token_digest: digest(token), webhook_secret: secret, state: "active")
    [endpoint, token, secret]
  end

  def self.url_for(plugin_id, token) = "#{SignalCraft.settings.public_base_url.to_s.chomp('/')}/integrations/#{plugin_id}/webhooks/#{token}"
end
