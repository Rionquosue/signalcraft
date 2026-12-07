# frozen_string_literal: true

module Media
  # What the Media page shows (design specifications/11-4): one workspace's
  # originals with their modified versions, the platforms each version was
  # made for, the library folders, filters and where each file is used.
  # A fixed number of queries per page.
  class Browser
    PER_PAGE = 60
    KINDS = %w[image video audio].freeze
    STATES = { "ready" => %w[ready], "checking" => %w[uploaded validating], "rejected" => %w[rejected failed] }.freeze

    attr_reader :workspace, :filters, :page

    def initialize(workspace, filters = {}, page: 1, trash: false)
      @workspace = workspace
      @filters = filters.to_h.symbolize_keys.slice(:folder, :kind, :state, :platform, :unused).compact_blank
      @page = [page.to_i, 1].max
      @trash = trash
    end

    # Library folders holding this workspace's originals ("" is the root).
    def folders
      @folders ||= LibraryFiles.visible_folders(live.where.not(library_path: nil).pluck(:library_path))
    end

    # Platforms the workspace's versions were made for, as [plugin_id, name].
    def platforms
      @platforms ||= MediaAssetTarget.joins(:plugin).where(workspace_id: workspace.id).distinct
                                     .pluck("plugins.plugin_id", Arel.sql("plugins.manifest->>'name'"))
                                     .map { |id, name| [id, name || id] }.sort_by(&:last)
    end

    def originals
      @originals ||= filtered.includes(:upload_session, variants: { targets: :plugin })
                             .order(created_at: :desc).offset((page - 1) * PER_PAGE).limit(PER_PAGE + 1).to_a
    end

    def more? = originals.size > PER_PAGE

    def shown = originals.first(PER_PAGE)

    # Number of posts using each asset (shared or one platform's media).
    def usage
      @usage ||= begin
        ids = shown.flat_map { |asset| [asset.id, *asset.variants.map(&:id)] }
        shared = PostMedia.where(media_asset_id: ids).group(:media_asset_id).distinct.count(:post_id)
        own = PostTargetMedia.joins(:post_target).where(media_asset_id: ids).group(:media_asset_id)
                             .distinct.count("post_targets.post_id")
        shared.merge(own) { |_id, a, b| a + b }
      end
    end

    private

    def live
      workspace.media_assets.where(kind: "original").where.not(state: "expired")
    end

    def base
      return live unless @trash

      workspace.media_assets.where(kind: "original", state: "expired")
               .where("library_path LIKE ?", LibraryFiles::TRASH_PATH)
    end

    def filtered
      scope = base
      if filters.key?(:folder)
        folder = filters[:folder] == "/" ? "" : filters[:folder]
        scope = folder.empty? ? scope.where("library_path NOT LIKE '%/%'") : scope.where("library_path LIKE ?", "#{MediaAsset.sanitize_sql_like(folder)}/%").where.not("library_path LIKE ?", "#{MediaAsset.sanitize_sql_like(folder)}/%/%")
      end
      scope = scope.where(media_kind: filters[:kind]) if KINDS.include?(filters[:kind])
      if filters[:state] == "missing"
        scope = scope.where.not(missing_at: nil)
      elsif STATES.key?(filters[:state])
        scope = scope.where(state: STATES[filters[:state]], missing_at: nil)
      end
      if filters[:platform]
        scope = scope.where(id: MediaAsset.joins(:targets).where(media_asset_targets: { plugin_id: filters[:platform] })
                                          .select(:source_asset_id))
      end
      if filters[:unused]
        scope = scope.where.not(id: PostMedia.select(:media_asset_id)).where.not(id: PostTargetMedia.select(:media_asset_id))
      end
      scope
    end
  end
end

#
# ============================================================================
# GLOSSARY: Media::Browser
# ============================================================================
#
# Media::Browser (this file)
#   PER_PAGE
#   KINDS
#   STATES
#   workspace, filters, page (readers)
#   initialize(workspace, filters = {}, page: 1)
#   folders                   Library folders holding this workspace's originals ("" is the root).
#   platforms                 Platforms the workspace's versions were made for, as [plugin_id, name].
#   originals
#   more?
#   shown
#   usage                     Number of posts using each asset (shared or one platform's media).
#   (private)
#   base
#   filtered
