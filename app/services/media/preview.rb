# frozen_string_literal: true

module Media
  # Serving validated media back to browsers (design specifications/02,
  # Validation, previews and processing): byte ranges are read from the
  # chunks that hold them, without concatenating the file, and each 206
  # response is capped so a thread is not held for a whole file.
  class Preview
    INLINE_TYPES = %w[
      image/png image/jpeg image/gif image/webp video/mp4 video/webm video/quicktime video/ogg
      audio/mp4 audio/mpeg audio/ogg audio/wav audio/flac audio/aac audio/webm
    ].freeze

    Response = Struct.new(:status, :range, :length, :body, keyword_init: true)

    attr_reader :asset

    def initialize(asset)
      @asset = asset
    end

    def inline? = INLINE_TYPES.include?(asset.content_type)

    def etag = %("#{asset.sha256.unpack1('H*')}")

    # Status, Content-Range, length and a streaming body for a Range header
    # (nil for the whole file). Nil when the range cannot be satisfied.
    def respond(range_header, cap: SignalCraft.settings.max_range_response_bytes)
      size = asset.byte_size
      return Response.new(status: 200, length: size, body: read(0, size)) if range_header.blank?

      match = range_header.match(/\Abytes=(\d*)-(\d*)\z/)
      return nil unless match && (match[1].present? || match[2].present?)

      if match[1].empty? # suffix range: the last n bytes
        first = [size - match[2].to_i, 0].max
        last = size - 1
      else
        first = match[1].to_i
        last = match[2].empty? ? size - 1 : [match[2].to_i, size - 1].min
      end
      return nil if first >= size || last < first

      last = [last, first + cap - 1].min
      Response.new(status: 206, range: "bytes #{first}-#{last}/#{size}", length: last - first + 1,
                   body: read(first, last - first + 1))
    end

    private

    # Yields the bytes from `offset`, chunk by chunk, using substring so only
    # the needed part of each chunk leaves the database.
    def read(offset, length)
      asset_id = asset.id
      Enumerator.new do |out|
        position = 0
        remaining = length
        MediaChunk.where(media_asset_id: asset_id).order(:seq).pluck(:seq, Arel.sql("octet_length(data)")).each do |seq, size|
          break if remaining <= 0

          if offset >= position + size
            position += size
            next
          end
          from = [offset - position, 0].max
          take = [size - from, remaining].min
          out << MediaChunk.where(media_asset_id: asset_id, seq: seq)
                           .pick(Arel.sql(MediaChunk.sanitize_sql_array(["substring(data from ? for ?)", from + 1, take])))
          remaining -= take
          position += size
        end
      end
    end
  end
end

#
# ============================================================================
# GLOSSARY: Media::Preview
# ============================================================================
#
# Media::Preview (this file)
#   INLINE_TYPES
#   Response (status, range, length, body)
#   asset (readers)
#   initialize(asset)
#   inline?
#   etag
#   respond(range_header, cap:)  Status, Content-Range, length and a streaming body for a Range header (nil for
#                             the whole file).
#   (private)
#   read(offset, length)      Yields the bytes from `offset`, chunk by chunk, using substring so only the needed
#                             part of each chunk leaves the database.
