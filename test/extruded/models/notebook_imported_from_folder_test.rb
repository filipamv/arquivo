require 'test_helper'

module Extruded
  class NotebookImportedFromFolderTest < ActiveSupport::TestCase
    test "changing an entry in a notebook imported from a folder writes nothing to disk" do
      enable_local_sync do |tmpdir|
        folder = File.join(tmpdir, "site")
        FileUtils.mkdir_p(folder)
        notebook = Notebook.create!(name: "site", import_path: folder)

        entry = notebook.entries.create!(body: "# A post")
        entry.update!(body: "# A post, edited")

        assert_empty Dir.glob(File.join(folder, "**", "*.yaml"))
        refute File.exist?(File.join(folder, ".git"))
        refute File.exist?(File.join(tmpdir, "arquivo", "notebooks", "site"))
      end
    end

    # Control: without an import_path, the same steps do write the entry.
    test "changing an entry in an ordinary notebook writes its YAML" do
      enable_local_sync do |tmpdir|
        notebook = Notebook.create!(name: "journal")
        entry = notebook.entries.create!(body: "# A post")

        assert File.exist?(entry.to_full_file_path(File.join(tmpdir, "arquivo")))
      end
    end

    test "an entry imported from a folder keeps the subject it was given" do
      notebook = Notebook.create!(name: "site", import_path: "/nonexistent/site", skip_local_sync: true)
      entry = notebook.entries.create!(subject: "From the front matter", body: "# From the body")

      assert_equal "From the front matter", entry.subject
    end

    # Control: in an ordinary notebook the subject comes from the body.
    test "an entry in an ordinary notebook takes its subject from the body" do
      notebook = Notebook.create!(name: "journal")
      entry = notebook.entries.create!(subject: "Ignored", body: "# From the body")

      assert_equal "From the body", entry.subject
    end
  end
end
