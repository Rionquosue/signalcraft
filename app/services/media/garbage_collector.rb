# frozen_string_literal: true

module Media
  # Removes media index entries nothing uses any more (design specifications/
  # 08, Retention; 11-5): marks unreferenced entries older than GRACE, clears
  # the mark when something uses them again, and deletes entries still
  # unreferenced GRACE after marking: a modified version's entry is deleted
  # (and its file once no workspace indexes it); an original's entry is
  # expired instead, so the library scan doesn't bring it back. Originals'
  # files are never deleted.
  class GarbageCollector
    GRACE = 7.days

    # Tables whose rows keep an entry alive.
    REFERENCES = [
      "NOT EXISTS (SELECT 1 FROM post_media r WHERE r.media_asset_id = media_assets.id)",
      "NOT EXISTS (SELECT 1 FROM post_target_media r WHERE r.media_asset_id = media_assets.id)",
      "NOT EXISTS (SELECT 1 FROM publish_attempt_media r WHERE r.media_asset_id = media_assets.id)",
      "NOT EXISTS (SELECT 1 FROM remote_media_handles r WHERE r.media_asset_id = media_assets.id)",
      "NOT EXISTS (SELECT 1 FROM signed_media_urls r WHERE r.media_asset_id = media_assets.id)",
      "NOT EXISTS (SELECT 1 FROM relay_media_grants r WHERE r.media_asset_id = media_assets.id)",
      <<~SQL.squish
        (media_assets.variant_key IS NULL OR media_assets.variant_key NOT LIKE 'crop-%' OR NOT EXISTS (
          SELECT 1 FROM post_targets t WHERE t.workspace_id = media_assets.workspace_id
          AND t.state IN ('draft', 'scheduled', 'retry_wait', 'blocked', 'needs_attention', 'publishing')
          AND t.provider_options @> jsonb_build_object('_video_crop',
            jsonb_build_object(COALESCE(media_assets.source_asset_id::text, ''),
              jsonb_build_object('approved_asset_id', media_assets.id::text)))
        ))
      SQL
    ].freeze

    Result = Struct.new(:marked, :unmarked, :deleted, :files_removed, keyword_init: true)

    def initialize(now: Time.current)
      @now = now
      @result = Result.new(marked: 0, unmarked: 0, deleted: 0, files_removed: 0)
    end

    def run
      @result.unmarked = MediaAsset.where.not(gc_marked_at: nil).where.not(id: unreferenced.select(:id))
                                   .update_all(gc_marked_at: nil, updated_at: @now)
      @result.marked = unreferenced.where(gc_marked_at: nil).where(created_at: ...(@now - GRACE))
                                   .update_all(gc_marked_at: @now, updated_at: @now)
      unreferenced.where(gc_marked_at: ...(@now - GRACE)).order(kind: :desc).pluck(:id).each { |id| sweep(id) }
      audit
      @result
    end

    # Entries with no references: not used by a post, target, attempt,
    # provider handle, fetch URL, relay grant, active processing or a variant.
    def unreferenced
      scope = MediaAsset.where.not(state: "uploading")
                        .where("library_path IS NULL OR library_path NOT LIKE ?", LibraryFiles::TRASH_PATH)
      REFERENCES.each { |condition| scope = scope.where(condition) }
      # Originals already removed from the index stay as expired entries.
      scope = scope.where.not("media_assets.kind = 'original' AND media_assets.state = 'expired'")
      # A video's thumbnail lives as long as the video (11-4).
      scope = scope.where("media_assets.variant_key IS NULL OR media_assets.variant_key NOT LIKE 'thumbnail-%'")
      scope.where("NOT EXISTS (SELECT 1 FROM media_assets v WHERE v.source_asset_id = media_assets.id)")
           .where("NOT EXISTS (SELECT 1 FROM processing_requests p WHERE (p.source_asset_id = media_assets.id
                   OR p.result_asset_id = media_assets.id) AND p.state IN (?))", ProcessingRequest::ACTIVE_STATES)
    end

    private

    # Deletes one entry after rechecking it under a row lock, so a post that
    # picked it up meanwhile keeps it.
    def sweep(id)
      MediaAsset.transaction do
        asset = MediaAsset.lock.find_by(id: id)
        next unless asset && unreferenced.exists?(id: id) && asset.gc_marked_at && asset.gc_marked_at < @now - GRACE

        @workspaces = (@workspaces || Hash.new(0)).tap { |counts| counts[asset.workspace_id] += 1 }
        ProcessingRequest.where(source_asset_id: id).or(ProcessingRequest.where(result_asset_id: id)).delete_all
        if asset.original?
          # Kept as an expired entry: its path stays known, so the library
          # scan doesn't import the file again.
          asset.update!(state: "expired", gc_marked_at: nil)
        else
          path = asset.library_path
          asset.destroy!
          remove_file(path) if path
        end
        @result.deleted += 1
      end
    end

    def remove_file(path)
      return if MediaAsset.exists?(library_path: path)

      file = Library.absolute(path)
      return unless file.file?

      file.delete
      @result.files_removed += 1
    end

    def audit
      Array(@workspaces).each do |workspace_id, count|
        AuditEvent.record!(action: "media.gc", workspace: Workspace.find(workspace_id),
                           details: { deleted: count, marked: @result.marked, files_removed: @result.files_removed })
      end
    end
  end
end

#
# ============================================================================
# GLOSSARY: Media::GarbageCollector
# ============================================================================
#
# Media::GarbageCollector (this file)
#   GRACE
#   REFERENCES                Tables whose rows keep an entry alive.
#   Result (marked, unmarked, deleted, files_removed)
#   initialize(now: Time.current)
#   run
#   unreferenced              Entries with no references: not used by a post, target, attempt, provider handle,
#                             fetch URL, relay grant, active processing or a variant.
#   (private)
#   sweep(id)                 Deletes one entry after rechecking it under a row lock, so a post that picked it
#                             up meanwhile keeps it.
#   remove_file(path)
#   audit
