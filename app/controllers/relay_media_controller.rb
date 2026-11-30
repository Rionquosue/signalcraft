# frozen_string_literal: true

# Media a relay fetches for one delivery (design specifications/10). The
# token in the URL is the permission: one asset, one delivery, one hour.
class RelayMediaController < ApplicationController
  include MediaStreaming

  allow_unauthenticated_access

  def show
    grant = RelayMediaGrant.find_live(params[:token])
    asset = grant&.media_asset
    return head :not_found unless asset&.ready? && grant.relay_delivery.social_account.plugin_id == params[:plugin_id]

    stream_media(asset, cache_control: "private, no-store")
  end
end

#
# ============================================================================
# GLOSSARY: RelayMediaController
# ============================================================================
#
# RelayMediaController (this file)
#   show
