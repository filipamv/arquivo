require 'test_helper'

module Extruded
  class EntryImporterTest < ActiveSupport::TestCase
    # A notebook imported from a folder has that folder as its to_folder_path,
    # so an imported entry that synced to git would write YAML into the
    # site's own source.
    test "importing a folder of markdown writes nothing into the folder" do
      enable_local_sync do |tmpdir|
        folder = File.join(tmpdir, "site")
        FileUtils.mkdir_p(folder)
        File.write(File.join(folder, "post.md"), "# A post\n\nHello.\n")

        SyncFromDisk.new(folder).import!

        assert_equal 1, Notebook.find_by!(import_path: folder).entries.count
        assert_equal ["post.md"], Dir.children(folder)
      end
    end
  end
end
