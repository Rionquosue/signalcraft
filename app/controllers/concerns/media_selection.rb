# frozen_string_literal: true

# Reads a media picker's fields, media[ASSET_ID][selected|position|alt_text],
# into [{ media_asset:, alt_text: }] in the chosen order (design
# specifications/05, Composer). Only ready originals of the workspace count.
module MediaSelection
  extend ActiveSupport::Concern

  private

  def selected_media(workspace, key = :media)
    raw = params.fetch(key, {})
    chosen = raw.permit(raw.keys.index_with { %i[selected position alt_text] }).to_h
                .select { |_id, item| item["selected"] == "1" }
    assets = access_policy(workspace.id).media.where(id: chosen.keys, kind: "original", state: "ready").index_by(&:id)
    chosen.filter_map { |id, item| assets[id] && [item["position"].to_i, item["alt_text"].to_s.strip, assets[id]] }
          .sort_by(&:first).map { |_position, alt, asset| { media_asset: asset, alt_text: alt.presence } }
          .first(Post::MAX_MEDIA)
  end

  def media_list(items) = items.map { |item| { media_asset: item.media_asset, alt_text: item.alt_text } }
end

#
# ============================================================================
# GLOSSARY: MediaSelection
# ============================================================================
#
# MediaSelection (this file)
#   (private)
#   selected_media(workspace, key = :media)
#   media_list(items)
