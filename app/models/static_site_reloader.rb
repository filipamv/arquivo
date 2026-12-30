require "json"

# Keeps a site's notebook in step with its input folder: imports the files
# added or changed since the last refresh, and destroys the entries of files
# that were deleted. The first refresh, with nothing recorded yet, imports
# the whole folder. Run by `rake static:refresh`, and before every request on
# the site preview (see ApplicationController#live_reload_notebook).
class StaticSiteReloader
  STYLESHEET_MANIFEST = "stylesheets/application.css.scss"

  def self.refresh!(import_path)
    new(import_path).refresh!
  end

  attr_reader :import_path, :importer

  def initialize(import_path)
    @import_path = import_path
    @importer = AdHocMarkdownImporter.new(import_path)
  end

  # Each file's mtime as of the last refresh, kept in the data folder next to
  # the database so it survives server restarts and code reloading.
  def map_path
    File.join(Setting.get(:arquivo, :arquivo_path), "static-reload", "#{File.basename(import_path)}.json")
  end

  def refresh!
    FileUtils.mkdir_p(File.dirname(map_path))
    File.open(map_path, File::RDWR | File::CREAT) do |map_file|
      # The server handles requests on several threads; refresh one at a time.
      map_file.flock(File::LOCK_EX)
      previous = parse(map_file.read)
      current = scan

      if previous.nil?
        importer.import!
      else
        apply_changes(previous, current)
      end

      map_file.rewind
      map_file.truncate(0)
      map_file.write(JSON.generate(current))
    end
  end

  private

  def scan
    paths = Dir.glob(File.join(import_path, AdHocMarkdownImporter::EVERYTHING_GLOB), File::FNM_DOTMATCH)
    paths.each_with_object({}) do |file_path, mtimes|
      relative_path = importer.path_to_relative_identifier(file_path, import_path)
      next if importer.skip_file_path?(relative_path, file_path)

      mtimes[relative_path] = File.mtime(file_path).strftime("%s.%N")
    end
  end

  def apply_changes(previous, current)
    notebook = importer.find_or_create_notebook
    changed = current.keys.select { |path| previous[path] != current[path] }
    deleted = previous.keys - current.keys

    changed.each { |path| importer.import_file!(notebook, File.join(import_path, path)) }
    # skip_local_sync: the folder is the source of truth, and syncing would
    # write into it.
    deleted.each do |path|
      entry = notebook.entries.find_by(source: path)
      entry&.skip_local_sync = true
      entry&.destroy
    end

    if (changed + deleted).any? { |path| path.start_with?("stylesheets/") }
      refresh_stylesheet(notebook)
    end
  end

  def refresh_stylesheet(notebook)
    # A re-imported manifest replaces the compiled stylesheet entry.
    importer.process_templates(notebook)

    # Otherwise only a file it imports changed: compile again.
    stylesheet = notebook.entries.manifests.find_by(identifier: "stylesheets/application.css")
    if stylesheet && File.exist?(File.join(import_path, STYLESHEET_MANIFEST))
      stylesheet.update!(body: importer.compile_stylesheet(notebook), skip_local_sync: true)
    end
  end

  def parse(contents)
    return nil if contents.strip.empty?

    JSON.parse(contents)
  rescue JSON::ParserError
    nil
  end
end
