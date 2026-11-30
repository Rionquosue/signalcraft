# frozen_string_literal: true

# A short link the host issues so clicks can be counted (design
# specifications/09, Tracked links): one per post target and destination,
# or one per account and destination for a profile link.
class TrackedLink < ApplicationRecord
  CODE_ALPHABET = [*"A".."Z", *"a".."z", *"0".."9"].freeze

  belongs_to :workspace
  belongs_to :social_account
  belongs_to :post_target, optional: true
  belongs_to :creator, class_name: "User", foreign_key: :created_by, optional: true
  has_many :link_clicks, dependent: :delete_all

  scope :active, -> { where(disabled_at: nil) }

  before_validation { self.code ||= self.class.new_code }

  def self.new_code = Array.new(10) { CODE_ALPHABET[SecureRandom.random_number(CODE_ALPHABET.size)] }.join

  def short_url = "#{SignalCraft.settings.public_base_url.to_s.chomp('/')}/r/#{code}"

  # The destination with UTM tags unless they are turned off (09, Redirect).
  def redirect_url
    return destination_url unless utm_enabled

    uri = URI(destination_url)
    tags = { utm_source: social_account.plugin_id, utm_medium: "social", utm_campaign: post_target&.post_id || "profile" }
    uri.query = [uri.query.presence, URI.encode_www_form(tags)].compact.join("&")
    uri.to_s
  end
end

#
# ============================================================================
# GLOSSARY: TrackedLink
# ============================================================================
#
# TrackedLink (this file)
#   Associations              belongs_to :workspace, belongs_to :social_account, belongs_to :post_target,
#                             belongs_to :creator, has_many :link_clicks
#   CODE_ALPHABET
#   active (scope)
#   self.new_code
#   short_url
#   redirect_url              The destination with UTM tags unless they are turned off (09, Redirect).
