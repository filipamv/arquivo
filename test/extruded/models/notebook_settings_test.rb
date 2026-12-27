require 'test_helper'

module Extruded
  class NotebookSettingsTest < ActiveSupport::TestCase
    test "a notebook imported from a folder leaves the subject out of an entry's page" do
      notebook = Notebook.create!(name: "site", import_path: "/nonexistent/site", skip_local_sync: true)

      assert notebook.settings.remove_subject?
    end

    test "an ordinary notebook keeps the subject in an entry's page" do
      notebook = Notebook.create!(name: "journal")

      refute notebook.settings.remove_subject?
    end

    test "the remove_subject setting overrides the default either way" do
      site = Notebook.create!(name: "site", import_path: "/nonexistent/site", skip_local_sync: true)
      site.settings.set("remove_subject", false)
      journal = Notebook.create!(name: "journal")
      journal.settings.set("remove_subject", true)

      refute site.settings.remove_subject?
      assert journal.settings.remove_subject?
    end
  end
end
