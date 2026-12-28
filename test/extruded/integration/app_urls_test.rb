require 'test_helper'

module Extruded
  # The app's pages have the paths a site's pages have (see the static mode
  # plan in plans/2026-12-27-replace-static-mode-with-a-site-preview).
  class AppUrlsTest < ActionDispatch::IntegrationTest
    setup do
      @current_notebook = Notebook.create!(name: "test-notebook")
    end

    test "a link to an entry ends in .html, and that path shows the entry" do
      if Arquivo.static? then return end

      entry = @current_notebook.entries.create!(identifier: "2021/hello", body: "# Hello\n\nworld")

      assert_equal "/filipamv/test-notebook/2021/hello.html", entry_path(entry)
      get entry_path(entry)
      assert_response :success
      assert_includes response.body, "world"
    end

    test "following a link to a missing entry offers to create it without the .html" do
      if Arquivo.static? then return end

      get "/filipamv/test-notebook/not-yet-written.html"

      assert_redirected_to "/filipamv/test-notebook/not-yet-written/edit"

      get "/filipamv/test-notebook/not-yet-written.htm"

      assert_redirected_to "/filipamv/test-notebook/not-yet-written/edit"
    end

    test "a document entry's file is served at the entry's own path" do
      if Arquivo.static? then return end

      entry = @current_notebook.entries.create!(identifier: "cv.pdf", kind: "document", hide: true)
      entry.files.attach(io: StringIO.new("%PDF pretend"), filename: "cv.pdf", content_type: "application/pdf")

      get entry_path(entry)

      assert_response :success
      assert_equal "%PDF pretend", response.body
      assert_equal "application/pdf", response.media_type
    end

    test "an attachment is served at its files path" do
      if Arquivo.static? then return end

      entry = @current_notebook.entries.create!(body: "a photo")
      entry.files.attach(io: StringIO.new("jpeg bytes"), filename: "photo.jpg", content_type: "image/jpeg")

      get files_entry_path(entry, owner: @current_notebook.owner, notebook: @current_notebook, filename: "photo.jpg")

      assert_response :success
      assert_equal "jpeg bytes", response.body
    end

    test "a stylesheet entry is served as CSS" do
      if Arquivo.static? then return end

      @current_notebook.entries.create!(identifier: "stylesheets/application.css", kind: "manifest", body: "body { color: red; }", hide: true)

      get "/filipamv/test-notebook/stylesheets/application.css"

      assert_response :success
      assert_equal "text/css", response.media_type
      assert_equal "body { color: red; }", response.body
    end

    test "a hashtag links to the tag's page, which lists only entries with that exact tag" do
      if Arquivo.static? then return end

      tagged = @current_notebook.entries.create!(body: "about #art")
      @current_notebook.entries.create!(body: "about #artist")

      html = EntryRenderer.new(tagged).render_html("about #art")
      assert_includes html, 'href="/filipamv/test-notebook/tags/art"'

      get "/filipamv/test-notebook/tags/art"
      assert_response :success
      assert_includes response.body, "about #art"
      refute_includes response.body, "about #artist"
    end

    test "a mention links to the contact's page" do
      if Arquivo.static? then return end

      entry = @current_notebook.entries.create!(body: "met @ana")

      html = EntryRenderer.new(entry).render_html("met @ana")
      assert_includes html, 'href="/filipamv/test-notebook/contacts/ana"'

      get "/filipamv/test-notebook/contacts/ana"
      assert_response :success
      assert_includes response.body, "met @ana"
    end

    test "a notebook that disables mentions has no contact pages" do
      if Arquivo.static? then return end

      @current_notebook.settings.set("disable_mentions", true)

      get "/filipamv/test-notebook/contacts/ana"
      assert_response :not_found
    end
  end
end
