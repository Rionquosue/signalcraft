# frozen_string_literal: true

require "digest"

module Media
  # Streaming access to an asset's PostgreSQL chunks: one chunk in memory at
  # a time (design specifications/02, PostgreSQL media storage).
  module Chunks
    module_function

    # Yields the asset's bytes chunk by chunk, in order.
    def reader(asset)
      Enumerator.new do |yielder|
        MediaChunk.where(media_asset_id: asset.id).order(:seq).pluck(:seq).each do |seq|
          yielder << MediaChunk.where(media_asset_id: asset.id, seq: seq).pick(:data)
        end
      end
    end

    # [byte count, SHA-256 hex] of the stored bytes.
    def digest(asset)
      sha = Digest::SHA256.new
      size = 0
      reader(asset).each do |data|
        size += data.bytesize
        sha << data
      end
      [size, sha.hexdigest]
    end

    # Appends streamed bytes to an incomplete asset in chunks of `chunk_bytes`.
    # Only whole chunks are written before #finish, each in its own statement,
    # so a resumed download continues after the chunks already stored.
    class Writer
      attr_reader :resume_offset

      def initialize(asset, chunk_bytes:)
        @asset_id = asset.id
        @chunk_bytes = chunk_bytes
        chunks = MediaChunk.where(media_asset_id: @asset_id)
        @seq = chunks.count
        @resume_offset = chunks.sum("octet_length(data)").to_i
        @buffer = +"".b
      end

      def <<(bytes)
        @buffer << bytes.b
        flush(@buffer.slice!(0, @chunk_bytes)) while @buffer.bytesize >= @chunk_bytes
        self
      end

      def finish
        flush(@buffer.slice!(0..)) unless @buffer.empty?
      end

      private

      def flush(data)
        MediaChunk.insert!({ media_asset_id: @asset_id, seq: @seq, data: data })
        @seq += 1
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
#   reader(asset)             Yields the asset's bytes chunk by chunk, in order.
#   digest(asset)             [byte count, SHA-256 hex] of the stored bytes.
#
# Media::Chunks::Writer
#   resume_offset (readers)
#   initialize(asset, chunk_bytes:)
#   <<(bytes)
#   finish
#   (private)
#   flush(data)
