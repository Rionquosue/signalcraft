# frozen_string_literal: true

module Media
  # Reads the PostgreSQL chunks of an upload in progress, one chunk in memory
  # at a time (design specifications/02, Chunked upload protocol). Completed
  # uploads live in the media library instead.
  module Chunks
    module_function

    # Yields the upload's bytes chunk by chunk, in order.
    def reader(asset)
      Enumerator.new do |yielder|
        MediaChunk.where(media_asset_id: asset.id).order(:seq).pluck(:seq).each do |seq|
          yielder << MediaChunk.where(media_asset_id: asset.id, seq: seq).pick(:data)
        end
      end
    end
  end
end

#
# ============================================================================
# GLOSSARY: Media::Chunks
# ============================================================================
#
# Media::Chunks (this file)
#   reader(asset)             Yields the upload's bytes chunk by chunk, in order.
