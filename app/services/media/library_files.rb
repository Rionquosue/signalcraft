# frozen_string_literal: true

module Media
  # File operations for the pooled library keep paths and attached asset IDs in sync.
  class LibraryFiles
    class Error < StandardError; end

    TRASH = "signalcraft-internal-trash"
    TRASH_PATH = "#{TRASH}/%"

    def initialize(user)
      @user = user
    end

    # Creates an empty folder at the currently selected library level.
    def create_folder(parent:, name:)
      Library.with_directory_lock do
        folder = directory(parent).join(component(name))
        raise Error, "That folder name is reserved." if folder == Library.root.join(TRASH)
        folder.mkdir
        relative(folder)
      end
    rescue Errno::EEXIST
      raise Error, "An item with that name already exists."
    rescue Errno::ENOENT, Errno::ENOTDIR
      raise Error, "The parent folder is no longer in the library."
    rescue Errno::EACCES, Errno::EPERM
      raise Error, "The library folder is not writable."
    end

    # Relocates the original and its versions without overwriting existing files.
    def move(asset, folder:, name:)
      change(asset) do |rows|
        parent = directory(folder)
        old_name = File.basename(asset.library_path)
        new_name = component(name)
        unless File.extname(new_name).casecmp?(File.extname(old_name))
          raise Error, "Keep the file’s existing extension when renaming it."
        end
        old_stem = File.basename(old_name, File.extname(old_name))
        new_stem = File.basename(new_name, File.extname(new_name))
        rows.map(&:library_path).uniq.to_h do |path|
          filename = path == asset.library_path ? new_name : File.basename(path).sub(/\A#{Regexp.escape(old_stem)}(?=_modified_)/, new_stem)
          [path, relative(parent.join(filename))]
        end
      end
    end

    # Moves unused files into a recoverable batch outside the public library.
    def trash(asset)
      change(asset, visibility: :trash) do |rows|
        batch = "#{TRASH}/#{SecureRandom.uuid}"
        rows.map(&:library_path).uniq.to_h { |path| [path, "#{batch}/#{path}"] }
      end
    end

    # Restores a trashed batch to its original folders, preserving asset IDs.
    def restore(asset)
      change(asset, visibility: :restore) do |rows|
        rows.map(&:library_path).uniq.to_h do |path|
          [path, path.split("/", 3).fetch(2)]
        end
      end
    end

    # Empty folders and ancestors of indexed files can be chosen as destinations.
    def self.visible_folders(paths)
      indexed = paths.flat_map do |path|
        parts = path.split("/")[0...-1]
        parts.each_index.map { |index| parts.first(index + 1).join("/") }
      end

      ([""] + indexed + empty_folders(Library.root)).uniq.sort
    end

    def self.empty_folders(parent)
      return [] unless parent.directory?

      parent.children.filter_map do |child|
        next if child.basename.to_s.start_with?(".") || child.symlink? || !child.directory?
        next if child == Library.root.join(TRASH)

        if child.children.empty?
          [child.relative_path_from(Library.root).to_s]
        else
          empty_folders(child)
        end
      end.flatten
    end
    private_class_method :empty_folders

    private

    def change(asset, visibility: nil)
      Library.with_directory_lock do
        moved = []
        begin
          MediaAsset.transaction do
            asset.reload
            trashed = asset.library_path.to_s.start_with?("#{TRASH}/")
            unless asset.original? && asset.library_path.present? &&
                   (visibility == :restore ? trashed : !trashed && asset.ready? && !asset.missing?)
              raise Error, "This file is unavailable for that action."
            end

            rows = affected_assets(asset, trashed: trashed)
            authorize!(rows)
            protect_processing!(rows)
            protect_references!(rows) if visibility == :trash
            paths = yield rows

            paths.each do |old_path, new_path|
              next if old_path == new_path

              source = file_at(old_path)
              target = file_at(new_path, create: visibility.present?)
              File.link(source, target)
              moved << [source, target]
              File.unlink(source)
            end

            rows.each do |row|
              updates = { library_path: paths.fetch(row.library_path) }
              updates[:original_filename] = File.basename(updates[:library_path]) if row.original?
              if visibility == :trash
                updates.merge!(state: "expired", gc_marked_at: nil)
              elsif visibility == :restore
                updates.merge!(state: "ready", missing_at: nil, gc_marked_at: nil)
              end
              row.update!(updates)
            end
            AuditEvent.record!(action: "media.file_#{visibility || 'move'}", actor: @user, subject: asset,
                               workspace: asset.workspace, details: { path: paths.fetch(asset.library_path) })
            paths.fetch(asset.library_path)
          end
        rescue StandardError
          moved.reverse_each do |source, destination|
            File.link(destination, source) unless source.exist?
            File.unlink(destination)
          end
          raise
        end
      end
    rescue Errno::EEXIST
      raise Error, "An item with that name already exists."
    rescue Errno::ENOENT, Errno::ENOTDIR
      raise Error, "The file or folder is no longer in the library."
    rescue Errno::EACCES, Errno::EPERM
      raise Error, "The library folder is not writable."
    rescue Errno::EXDEV
      raise Error, "The destination is on a different storage volume."
    end

    def affected_assets(asset, trashed:)
      if trashed
        batch = asset.library_path.split("/").first(2).join("/")
        return MediaAsset.where("library_path LIKE ?", "#{MediaAsset.sanitize_sql_like(batch)}/%").order(:id).lock.to_a
      end

      originals = MediaAsset.where(kind: "original", library_path: asset.library_path)
      variants = MediaAsset.where(source_asset_id: originals.select(:id))
      paths = variants.where.not(library_path: nil).pluck(:library_path)
      MediaAsset.where(library_path: [asset.library_path, *paths]).order(:id).lock.to_a
    end

    # The library is shared: every workspace indexing the file must allow the change.
    def authorize!(rows)
      workspace_ids = rows.map(&:workspace_id).uniq
      unless workspace_ids.all? { |id| Access::WorkspacePolicy.new(@user, id).workspace_allowed?("manage_library_files") }
        raise Error, "Every workspace using this file must give you the Library files permission."
      end
    end

    def protect_processing!(rows)
      ids = rows.map(&:id)
      if ProcessingRequest.active.where(source_asset_id: ids).or(ProcessingRequest.active.where(result_asset_id: ids)).exists?
        raise Error, "Wait until media processing finishes."
      end
    end

    def protect_references!(rows)
      if rows.any? { |row| !row.ready? || row.missing? }
        raise Error, "Only available files and versions can be moved to Trash."
      end
      ids = rows.map(&:id)
      unused = GarbageCollector::REFERENCES.reduce(MediaAsset.where(id: ids)) { |scope, check| scope.where(check) }
      raise Error, "Remove this file from the posts or deliveries using it first." unless unused.count == ids.size
    end

    def directory(path, create: false, trash: false)
      parts = path.present? && path != "/" ? path.to_s.split("/", -1) : []
      parts.each_with_index.reduce(Library.root) do |parent, (name, index)|
        raise Error, "That folder is reserved." if !trash && index.zero? && name == TRASH

        folder = parent.join(component(name))
        raise Error, "Links to other folders cannot be used here." if folder.symlink?
        folder.mkdir if create && !folder.exist?
        raise Errno::ENOTDIR unless folder.directory?
        folder
      end
    end

    def file_at(path, create: false)
      dirname = File.dirname(path)
      file = directory(dirname == "." ? "" : dirname, create: create, trash: true).join(component(File.basename(path)))
      raise Error, "Links to other files cannot be used here." if file.symlink?
      file
    end

    def component(value)
      name = value.to_s
      if name.blank? || name != name.strip || name.start_with?(".") || name.match?(/[[:cntrl:]\/\\]/) ||
         name.bytesize > Library::MAX_NAME_BYTES
        raise Error, "Use a non-hidden name without slashes or control characters."
      end
      name
    end

    def relative(path) = path.relative_path_from(Library.root).to_s
  end
end

#
# ============================================================================
# GLOSSARY: Media::LibraryFiles
# ============================================================================
#
# Media::LibraryFiles (this file)
#   Error
#   TRASH, TRASH_PATH
#   create_folder(parent:, name:)  Creates an empty folder at the selected library level.
#   move(asset, folder:, name:)    Relocates an original and its versions without overwriting.
#   trash(asset)                   Moves unused files into a recoverable batch.
#   restore(asset)                 Restores a batch to its original folders.
#   self.visible_folders(paths)   Lists empty folders and ancestors of indexed files.
#   (private)
#   self.empty_folders(parent)
#   change(asset, visibility:)
#   affected_assets(asset, trashed:)
#   authorize!(rows)          The library is shared: every workspace indexing the file must allow the change.
#   protect_processing!(rows)
#   protect_references!(rows)
#   directory(path, create:, trash:)
#   file_at(path, create:)
#   component(value)
#   relative(path)
