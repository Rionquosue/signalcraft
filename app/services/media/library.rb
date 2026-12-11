# frozen_string_literal: true

require "digest"
require "fileutils"

module Media
  # The pooled media library (design specifications/02, Media library): every
  # original and modified version is a plain file under MEDIA_LIBRARY_PATH,
  # with a readable name. Workspaces index files through media_assets rows,
  # which store paths relative to the library.
  module Library
    # The asset's file is not in the library.
    class Missing < StandardError; end

    # Files being written (downloads, completing uploads); hidden from the scan.
    INCOMING = ".incoming"
    READ_BYTES = 65_536
    MAX_NAME_BYTES = 255
    # tortilla_modified_webp_1920x1080.webp, interview_modified_mp3_2.mp3
    MODIFIED_NAME = /\A(?<stem>.+)_modified_(?<format>[a-z0-9]+)(?:_(?<width>\d+)x(?<height>\d+))?(?:_\d+)?\.[^.]+\z/

    class << self
      attr_writer :root

      # The library directory; relative settings are taken from the app root.
      def root
        @root ||= begin
          path = Pathname.new(SignalCraft.settings.media_library_path)
          path.absolute? ? path : SignalCraft.root.join(path)
        end
      end

      # Serializes the file manager and scans of the shared media directory.
      def with_directory_lock
        FileUtils.mkdir_p(root)
        File.open(root.join(".library.lock"), File::RDWR | File::CREAT, 0o600) do |lock|
          lock.flock(File::LOCK_EX)
          yield
        end
      end

      # The absolute path for a library path, refusing anything outside the library.
      def absolute(relative)
        path = root.join(relative.to_s).expand_path
        base = root.expand_path.to_s
        raise ArgumentError, "path outside the media library" unless path.to_s.start_with?("#{base}/")

        path
      end

      def exist?(asset) = asset.library_path.present? && absolute(asset.library_path).file?

      # Yields the asset's bytes from `offset`, at most `length` of them, a
      # small piece at a time. Raises Missing when the file is gone.
      def reader(asset, offset: 0, length: nil)
        path = asset.library_path && absolute(asset.library_path)
        raise Missing, "#{asset.library_path || asset.id} is not in the media library" unless path&.file?

        Enumerator.new do |out|
          File.open(path, "rb") do |file|
            file.seek(offset)
            remaining = length || (file.size - offset)
            while remaining.positive? && (data = file.read([READ_BYTES, remaining].min))
              out << data
              remaining -= data.bytesize
            end
          end
        end
      end

      # [byte count, SHA-256 hex] of a file.
      def digest(path)
        sha = Digest::SHA256.new
        size = 0
        File.open(path, "rb") do |file|
          while (data = file.read(READ_BYTES))
            sha << data
            size += data.bytesize
          end
        end
        [size, sha.hexdigest]
      end

      # Where an incomplete file for the asset is written.
      def incoming_path(asset_id)
        dir = root.join(INCOMING)
        FileUtils.mkdir_p(dir)
        dir.join("#{asset_id}.part")
      end

      # A file name safe to store: no folders, control characters or leading
      # dots, at most MAX_NAME_BYTES bytes, keeping the extension.
      def safe_name(filename, fallback:)
        name = File.basename(filename.to_s.tr("\\", "/")).gsub(/[[:cntrl:]\/]/, "").strip.sub(/\A\.+/, "")
        name = fallback if name.empty?
        ext = File.extname(name)[0, 16]
        stem = File.basename(name, File.extname(name))
        # Room is kept for a _2, _3, … suffix.
        stem = stem.byteslice(0, MAX_NAME_BYTES - 8 - ext.bytesize).scrub("") if (stem + ext).bytesize > MAX_NAME_BYTES - 8
        stem = fallback if stem.empty?
        "#{stem}#{ext}"
      end

      # `name` inside `folder` (a library folder chosen on the Media page), or
      # in the root when the folder is blank, hidden or outside the library.
      def folder_path(folder, name)
        folder = folder.to_s.split("/").reject { |part| part.empty? || part.start_with?(".") }.join("/")
        return name if folder.empty? || folder.split("/").first == LibraryFiles::TRASH

        absolute(File.join(folder, name)) # raises when outside the library
        File.join(folder, name)
      rescue ArgumentError
        name
      end

      # The modified-version name beside its source:
      # tortilla.png -> tortilla_modified_webp_1920x1080.webp
      def modified_name(source_path, format:, width: nil, height: nil)
        dir = File.dirname(source_path)
        stem = File.basename(source_path, File.extname(source_path))
        size = width.to_i.positive? && height.to_i.positive? ? "_#{width.to_i}x#{height.to_i}" : ""
        name = safe_name("#{stem}_modified_#{format}#{size}.#{format}", fallback: "media")
        dir == "." ? name : File.join(dir, name)
      end

      # Moves a finished file to `wanted` (a library path), or to wanted_2,
      # wanted_3, … when that name is taken. Returns the path used.
      def place!(file, wanted)
        dir = File.dirname(wanted)
        ext = File.extname(wanted)
        stem = File.basename(wanted, ext)
        FileUtils.mkdir_p(absolute(File.join(dir, "x")).dirname)
        (1..10_000).each do |n|
          name = n == 1 ? "#{stem}#{ext}" : "#{stem}_#{n}#{ext}"
          relative = dir == "." ? name : File.join(dir, name)
          begin
            File.link(file, absolute(relative)) # fails if the name exists, so two writers never share a name
          rescue Errno::EEXIST
            next
          end
          File.unlink(file)
          return relative
        end
        raise "no free name for #{wanted}"
      end

      # The library path of a file already holding these bytes, if any.
      def existing_file(sha256, byte_size)
        MediaAsset.where(sha256: sha256, byte_size: byte_size, missing_at: nil).where.not(library_path: nil)
                  .distinct.pluck(:library_path).find { |path| absolute(path).file? }
      end

      # Deletes a file this code wrote but no longer needs.
      def discard(path)
        File.unlink(path) if path && File.exist?(path)
      end
    end
  end
end

#
# ============================================================================
# GLOSSARY: Media::Library
# ============================================================================
#
# Media::Library (this file)
#   INCOMING                  Files being written (downloads, completing uploads); hidden from the scan.
#   READ_BYTES
#   MAX_NAME_BYTES
#   MODIFIED_NAME             tortilla_modified_webp_1920x1080.webp, interview_modified_mp3_2.mp3
#   root (writers)
#   self.root                 The library directory; relative settings are taken from the app root.
#   self.with_directory_lock  Serializes the file manager and scans of the shared media directory.
#   self.absolute(relative)   The absolute path for a library path, refusing anything outside the library.
#   self.exist?(asset)
#   self.reader(asset, offset: 0, length: nil)  Yields the asset's bytes from `offset`, at most `length` of
#                             them, a small piece at a time.
#   self.digest(path)         [byte count, SHA-256 hex] of a file.
#   self.incoming_path(asset_id)  Where an incomplete file for the asset is written.
#   self.safe_name(filename, fallback:)  A file name safe to store: no folders, control characters or leading
#                             dots, at most MAX_NAME_BYTES bytes, keeping the extension.
#   self.folder_path(folder, name)  `name` inside `folder` (a library folder chosen on the Media page), or in
#                             the root when the folder is blank, hidden or outside the library.
#   self.modified_name(source_path, format:, width:, height:)  The modified-version name beside its source:
#                             tortilla.png -> tortilla_modified_webp_1920x1080.webp
#   self.place!(file, wanted)  Moves a finished file to `wanted` (a library path), or to wanted_2, wanted_3, …
#                             when that name is taken.
#   self.existing_file(sha256, byte_size)  The library path of a file already holding these bytes, if any.
#   self.discard(path)        Deletes a file this code wrote but no longer needs.
