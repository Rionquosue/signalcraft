# frozen_string_literal: true

require "find"
require "rack/mime"

module Media
  # Scans the media library and every subfolder (design specifications/02,
  # Library scan): imports new files as originals into every workspace's
  # index, indexes files named like modified versions against their source,
  # marks indexed files that are gone as missing, and follows moved files by
  # their checksum. Hidden files and folders are skipped.
  class LibraryScan
    # Files changed this recently may still be being written.
    SETTLE = 60.seconds

    Result = Struct.new(:imported, :variants, :missing, :moved, keyword_init: true)

    def initialize(now: Time.current)
      @now = now
      @result = Result.new(imported: 0, variants: 0, missing: 0, moved: 0)
    end

    def run
      return @result unless Library.root.directory?

      Library.with_directory_lock do
        files = library_files
        indexed = MediaAsset.where.not(library_path: nil).distinct.pluck(:library_path).to_set
        mark_missing(files)
        (files.keys - indexed.to_a).sort_by { |path| modified?(path) ? 1 : 0 }.each { |path| add(path, files) }
        @result
      end
    end

    private

    # Library path => absolute path, for every settled regular file.
    def library_files
      root = Library.root.expand_path
      files = {}
      Find.find(root.to_s) do |absolute|
        next if absolute == root.to_s

        if File.basename(absolute).start_with?(".") || absolute == root.join(LibraryFiles::TRASH).to_s
          Find.prune
        elsif File.file?(absolute) && !File.symlink?(absolute) && File.mtime(absolute) <= @now - SETTLE
          files[absolute.delete_prefix("#{root}/")] = absolute
        end
      end
      files
    end

    def mark_missing(files)
      live = MediaAsset.where.not(library_path: nil).where.not(state: %w[failed expired rejected])
      gone = live.where(missing_at: nil).distinct.pluck(:library_path) - files.keys
      @result.missing = live.where(library_path: gone, missing_at: nil).update_all(missing_at: @now, updated_at: @now) if gone.any?
      back = live.where.not(missing_at: nil).distinct.pluck(:library_path) & files.keys
      live.where(library_path: back).update_all(missing_at: nil, updated_at: @now) if back.any?
    end

    def add(path, files)
      size, hex = Library.digest(files.fetch(path))
      return if size.zero? || size > SignalCraft.settings.max_upload_bytes

      sha256 = [hex].pack("H*")
      return if moved(path, sha256, size)

      source = modified?(path) && source_for(path, files)
      source ? add_variant(path, source, sha256, size) : add_original(path, sha256, size)
    end

    # A missing file with these bytes has moved here.
    def moved(path, sha256, size)
      count = MediaAsset.where(sha256: sha256, byte_size: size).where.not(missing_at: nil)
                        .update_all(library_path: path, missing_at: nil, updated_at: @now)
      @result.moved += count
      count.positive?
    end

    def modified?(path) = File.basename(path).match?(Library::MODIFIED_NAME)

    # The source file beside a modified version: same folder, the name
    # before "_modified_", any extension.
    def source_for(path, files)
      stem = File.basename(path).match(Library::MODIFIED_NAME)[:stem]
      dir = File.dirname(path)
      files.keys.find do |candidate|
        candidate != path && File.dirname(candidate) == dir && File.basename(candidate, File.extname(candidate)) == stem
      end
    end

    # Into each workspace that has room and not already these bytes; then
    # validated like an upload.
    def add_original(path, sha256, size)
      Workspace.find_each do |workspace|
        next if MediaAsset.where(workspace: workspace, kind: "original", sha256: sha256)
                          .where.not(state: %w[failed expired rejected]).exists?
        next if Uploads.workspace_usage(workspace) + size > workspace.media_quota_bytes

        MediaAsset.transaction do
          asset = MediaAsset.create!(workspace: workspace, kind: "original", state: "uploaded", byte_size: size,
                                     sha256: sha256, original_filename: File.basename(path)[0, 255],
                                     declared_content_type: Rack::Mime.mime_type(File.extname(path), nil),
                                     library_path: path)
          Media.validate!(asset)
        end
        @result.imported += 1
      end
    end

    # As a variant of the source in each workspace indexing it, with no
    # platform recorded. A file of a type that isn't media is added as an original.
    def add_variant(path, source_path, sha256, size)
      content_type = Rack::Mime.mime_type(File.extname(path), nil)
      kind = content_type&.split("/")&.first
      return add_original(path, sha256, size) unless %w[image video audio].include?(kind)

      key = "file:#{File.basename(path)}"[0, 128]
      MediaAsset.where(library_path: source_path, kind: "original", state: "ready", protection_declared: false).find_each do |source|
        next if source.variants.where(variant_key: key).where.not(state: %w[failed expired]).exists?

        MediaAsset.create!(workspace_id: source.workspace_id, kind: "variant", source_asset: source,
                           source_protection_declared: false, variant_key: key, state: "ready", byte_size: size,
                           sha256: sha256, content_type: content_type, media_kind: kind, library_path: path,
                           ready_at: @now)
        @result.variants += 1
      end
    end
  end
end

#
# ============================================================================
# GLOSSARY: Media::LibraryScan
# ============================================================================
#
# Media::LibraryScan (this file)
#   SETTLE                    Files changed this recently may still be being written.
#   Result (imported, variants, missing, moved)
#   initialize(now: Time.current)
#   run
#   (private)
#   library_files             Library path => absolute path, for every settled regular file.
#   mark_missing(files)
#   add(path, files)
#   moved(path, sha256, size)  A missing file with these bytes has moved here.
#   modified?(path)
#   source_for(path, files)   The source file beside a modified version: same folder, the name before
#                             "_modified_", any extension.
#   add_original(path, sha256, size)  Into each workspace that has room and not already these bytes; then
#                             validated like an upload.
#   add_variant(path, source_path, sha256, size)  As a variant of the source in each workspace indexing it, with
#                             no platform recorded.
