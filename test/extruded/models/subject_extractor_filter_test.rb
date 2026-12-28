require 'test_helper'

module Extruded
  class SubjectExtractorFilterTest < ActiveSupport::TestCase
    test "leaving the subject out of the body leaves no blank line where it was" do
      notebook = Notebook.create!(name: "site")
      entry = notebook.entries.create!(body: "")

      html = EntryRenderer.new(entry).render_html("# Title\n\nBody", remove_subject: true)

      assert_equal %(<p data-sourcepos="3:1-3:4">Body</p>), html
    end
  end
end
