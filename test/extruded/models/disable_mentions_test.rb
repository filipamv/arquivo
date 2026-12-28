require 'test_helper'

module Extruded
  class DisableMentionsTest < ActiveSupport::TestCase
    test "a notebook that disables mentions doesn't link them" do
      notebook = Notebook.create!(name: "site")
      notebook.settings.set("disable_mentions", true)
      entry = notebook.entries.create!(body: "")

      html = EntryRenderer.new(entry).render_html("hello @foo")

      refute_includes html, "user-mention"
    end

    # Control: mentions are linked in notebooks that don't disable them.
    test "a notebook that doesn't disable mentions links them" do
      notebook = Notebook.create!(name: "journal")
      entry = notebook.entries.create!(body: "")

      html = EntryRenderer.new(entry).render_html("hello @foo")

      assert_includes html, "user-mention"
    end
  end
end
