# frozen_string_literal: true

# A provider's reference to media uploaded for one account (design
# specifications/04, Remote media handles): reused until it expires,
# reuploaded after. While pending, `handle` holds the addon's checkpoint.
class RemoteMediaHandle < ApplicationRecord
  belongs_to :social_account
  belongs_to :media_asset

  string_enum :state, %w[pending ready failed expired]
  encrypts :handle

  # Ready and not expiring within `margin`.
  def usable?(now: Time.current, margin: 5.minutes)
    ready? && (expires_at.nil? || expires_at > now + margin)
  end

  def data = handle && JSON.parse(handle)
end
