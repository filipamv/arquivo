require 'test_helper'

module Extruded
  # A notebook imported from a folder has that folder as its to_folder_path,
  # so an entry the import saves without skip_local_sync would write YAML,
  # and a git repository, into the site's own source.
  class FolderImportTest < ActiveSupport::TestCase
    test "importing a folder writes nothing into it" do
      with_site_folder do |folder|
        SyncFromDisk.new(folder).import!

        notebook = Notebook.find_by!(import_path: folder)
        assert notebook.entries.find_by(identifier: "stylesheets/application.css"), "the stylesheet should compile"
        assert_equal original_files, files_in(folder)
      end
    end

    test "reloading a folder after edits and deletions writes nothing into it" do
      with_site_folder do |folder|
        StaticSiteReloader.refresh!(folder)

        File.write(File.join(folder, "stylesheets/_colours.scss"), "$ink: blue;\n")
        File.delete(File.join(folder, "gone.md"))
        later = Time.now + 60
        File.utime(later, later, File.join(folder, "stylesheets/_colours.scss"))
        StaticSiteReloader.refresh!(folder)

        assert_nil Notebook.find_by!(import_path: folder).entries.find_by(source: "gone.md")
        assert_equal original_files - ["gone.md"], files_in(folder)
      end
    end

    test "pulling a notebook imported from a folder writes nothing into it" do
      with_site_folder do |folder|
        SyncFromDisk.new(folder).import!

        Notebook.find_by!(import_path: folder).pull_from_git!

        assert_equal original_files, files_in(folder)
      end
    end

    def original_files
      ["gone.md", "photo.jpg", "post.md", "stylesheets/_colours.scss", "stylesheets/application.css.scss"]
    end

    def with_site_folder
      enable_local_sync do |tmpdir|
        folder = File.join(tmpdir, "site")
        FileUtils.mkdir_p(File.join(folder, "stylesheets"))
        File.write(File.join(folder, "post.md"), "# A post\n\nHello.\n")
        File.write(File.join(folder, "gone.md"), "# Soon gone\n")
        File.write(File.join(folder, "photo.jpg"), "jpeg bytes")
        File.write(File.join(folder, "stylesheets/_colours.scss"), "$ink: black;\n")
        File.write(File.join(folder, "stylesheets/application.css.scss"), "@import 'colours';\nbody { color: $ink; }\n")
        yield folder
      end
    end

    # Everything in the folder, hidden files and folders (such as .git) included.
    def files_in(folder)
      Dir.glob("**/*", File::FNM_DOTMATCH, base: folder).reject { |p| File.basename(p).match?(/\A\.\.?\z/) || File.directory?(File.join(folder, p)) }.sort
    end
  end
end
