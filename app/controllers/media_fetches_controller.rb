# frozen_string_literal: true

# Provider fetches of signed media URLs (design specifications/02, Signed
# provider fetches). No session: the unguessable token is the permission,
# scoped to one validated asset, expiring and revocable.
class MediaFetchesController < ApplicationController
  include MediaStreaming

  allow_unauthenticated_access

  def show
    url = SignedMediaUrl.find_live(params[:token])
    asset = url&.media_asset
    return head :not_found unless asset&.ready?

    SignedMediaUrl.where(id: url.id).update_all(["fetch_count = fetch_count + 1, last_fetched_at = ?", Time.current])
    stream_media(asset, cache_control: "private, no-store")
  end
end

#
# ============================================================================
# GLOSSARY: MediaFetchesController
# ============================================================================
#
# MediaFetchesController (this file)
#   show
