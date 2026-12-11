# frozen_string_literal: true

require "digest"

module Media
  # Browser-side chunked uploads (design specifications/02, Chunked upload
  # protocol). Each chunk is stored in PostgreSQL in one short transaction;
  # completion verifies the byte count and contiguous chunks, writes the file
  # to the media library, deletes the chunks and queues validation.
  module Uploads
    SESSION_LIFETIME = 24.hours

    # A refused upload request, with the HTTP status to answer with.
    class Error < StandardError
      attr_reader :status

      def initialize(message, status: :unprocessable_entity)
        super(message)
        @status = status
      end
    end

    module_function

    # Creates an incomplete original and its upload session.
    def start!(workspace:, user:, byte_size:, content_type: nil, filename: nil, now: Time.current)
      settings = SignalCraft.settings
      byte_size = Integer(byte_size, exception: false)
      unless byte_size&.between?(1, settings.max_upload_bytes)
        raise Error.new("Files can be at most #{settings.max_upload_bytes} bytes.", status: :content_too_large)
      end
      if UploadSession.in_progress.where(user: user).count >= settings.max_uploads_per_user
        raise Error.new("Finish or cancel your other uploads first.", status: :too_many_requests)
      end
      if workspace_usage(workspace) + byte_size > workspace.media_quota_bytes
        raise Error.new("This workspace has used its media storage.", status: :content_too_large)
      end

      MediaAsset.transaction do
        asset = MediaAsset.create!(workspace: workspace, kind: "original", state: "uploading", byte_size: byte_size,
                                   declared_content_type: content_type.to_s[0, 255].presence,
                                   original_filename: File.basename(filename.to_s)[0, 255].presence, uploader: user)
        UploadSession.create!(workspace: workspace, media_asset: asset, user: user, expected_size: byte_size,
                              chunk_size: settings.media_chunk_bytes, expires_at: now + SESSION_LIFETIME)
      end
    end

    # Bytes held by the workspace's stored assets, for the quota.
    def workspace_usage(workspace)
      MediaAsset.where(workspace: workspace).where.not(state: %w[failed expired rejected]).sum(:byte_size)
    end

    # Stores chunk `seq`. Re-sending identical bytes is a no-op; different
    # bytes for a stored sequence are a conflict.
    def store_chunk!(session, seq, data)
      seq = Integer(seq, exception: false)
      raise Error.new("No such chunk.", status: :not_found) unless seq&.between?(0, session.expected_chunks - 1)

      expected = seq == session.expected_chunks - 1 ? session.expected_size - (seq * session.chunk_size) : session.chunk_size
      raise Error.new("Chunk #{seq} must be #{expected} bytes.", status: :bad_request) unless data.bytesize == expected

      session.with_lock do
        raise Error.new("This upload is already complete.", status: :conflict) if session.completed_at?

        inserted = MediaChunk.insert_all([{ media_asset_id: session.media_asset_id, seq: seq, data: data }],
                                         unique_by: %i[media_asset_id seq])
        next :stored if inserted.length == 1

        stored = MediaChunk.where(media_asset_id: session.media_asset_id, seq: seq).pick(:data)
        raise Error.new("Chunk #{seq} was already stored with different bytes.", status: :conflict) unless stored == data

        :unchanged
      end
    end

    def received(session)
      MediaChunk.where(media_asset_id: session.media_asset_id).order(:seq).pluck(:seq)
    end

    # Verifies the upload, writes it to the media library (or reuses a
    # library file with the same bytes), deletes its chunks and queues validation.
    def complete!(session, folder: nil, now: Time.current, visible_assets: nil)
      # Serialize completion and chunk writes for this session so retries
      # cannot reopen the shared incoming path or recreate a consumed chunk.
      session.with_lock do
        asset = session.media_asset
        if session.completed_at
          existing = duplicate_of(asset)
          require_visible_duplicate!(existing, visible_assets)
          next existing || asset
        end

        count, bytes = MediaChunk.where(media_asset_id: asset.id).pick(Arel.sql("count(*), coalesce(sum(octet_length(data)), 0)"))
        unless count == session.expected_chunks && bytes == session.expected_size &&
               received(session) == (0...session.expected_chunks).to_a
          raise Error.new("Some chunks are missing.", status: :conflict)
        end

        incoming = Library.incoming_path(asset.id)
        sha = Digest::SHA256.new
        File.open(incoming, "wb") do |file|
          Chunks.reader(asset).each do |data|
            file.write(data)
            sha << data
          end
        end
        sha256 = [sha.hexdigest].pack("H*")
        if (existing = ready_original(asset.workspace_id, sha256))
          # Already in this workspace's library: link to it instead (11-5).
          Library.discard(incoming)
          require_visible_duplicate!(existing, visible_assets)
          next expire_duplicate!(session, asset, existing, sha256, now)
        end

        path = Library.existing_file(sha256, bytes)
        placed = path.nil?
        if placed
          name = Library.safe_name(asset.original_filename, fallback: "upload-#{asset.id.first(8)}")
          path = Library.place!(incoming, Library.folder_path(folder, name))
        else
          Library.discard(incoming)
        end

        asset.update!(state: "uploaded", sha256: sha256, library_path: path)
        MediaChunk.where(media_asset_id: asset.id).delete_all
        session.update!(completed_at: now)
        Media.validate!(asset)
        asset.reload
      end
    end

    def require_visible_duplicate!(asset, visible_assets)
      return unless asset && visible_assets
      return if visible_assets.exists?(id: asset.id)

      raise Error.new("This upload could not be added to your library.", status: :unprocessable_entity)
    end

    # The workspace's ready original with these bytes, if any.
    def ready_original(workspace_id, sha256)
      MediaAsset.find_by(workspace_id: workspace_id, kind: "original", state: "ready", sha256: sha256,
                         protection_declared: false)
    end

    # The existing entry a completed duplicate upload points to.
    def duplicate_of(asset)
      asset.expired? && asset.sha256 ? ready_original(asset.workspace_id, asset.sha256) : nil
    end

    def expire_duplicate!(session, asset, existing, sha256, now)
      MediaAsset.transaction do
        session.lock!
        asset.update!(state: "expired", sha256: sha256)
        MediaChunk.where(media_asset_id: asset.id).delete_all
        session.update!(completed_at: now) unless session.completed_at
      end
      existing
    end

    # Removes abandoned uploads and their chunks (02: after 24 hours).
    def expire!(now: Time.current)
      ids = UploadSession.where(completed_at: nil).where("expires_at <= ?", now).pluck(:media_asset_id)
      ids.each_slice(100).sum { |slice| MediaAsset.where(id: slice, state: "uploading").destroy_all.size }
    end
  end
end

#
# ============================================================================
# GLOSSARY: Media::Uploads
# ============================================================================
#
# Media::Uploads (this file)
#   SESSION_LIFETIME
#   start!(workspace:, user:, byte_size:, content_type:, filename:, now:)  Creates an incomplete original and
#                             its upload session.
#   workspace_usage(workspace)  Bytes held by the workspace's stored assets, for the quota.
#   store_chunk!(session, seq, data)  Stores chunk `seq`.
#   received(session)
#   complete!(session, folder: nil, now: Time.current, visible_assets: nil)  Verifies the upload, writes it to
#                             the media library (or reuses a library file with the same bytes), deletes its
#                             chunks and queues validation.
#   ready_original(workspace_id, sha256)  The workspace's ready original with these bytes, if any.
#   duplicate_of(asset)       The existing entry a completed duplicate upload points to.
#   expire_duplicate!(session, asset, existing, sha256, now)
#   require_visible_duplicate!(asset, visible_assets)  Refuses a duplicate the uploader can't see in their library.
#   expire!(now: Time.current)  Removes abandoned uploads and their chunks (02: after 24 hours).
#
# Media::Uploads::Error
#   status (readers)
#   initialize(message, status: :unprocessable_entity)
