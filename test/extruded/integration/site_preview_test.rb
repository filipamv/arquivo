require 'test_helper'

module Extruded
  # The site preview: the same paths as the app, on the preview host, showing
  # a notebook with its site's templates, read-only.
  class SitePreviewTest < ActionDispatch::IntegrationTest
    test "the preview renders a notebook with its site's templates; the app's host renders the app" do
      if Arquivo.static? then return end

      with_site("simple_site_with_custom_layouts") do |notebook|
        host! Arquivo.preview_host
        get "/filipamv/#{notebook}/"
        assert_response :success
        assert_select "h1", text: "Custom timeline index!!!!"

        host! "www.example.com"
        get "/filipamv/#{notebook}/"
        assert_response :success
        assert_select "h1", text: "Custom timeline index!!!!", count: 0
      end
    end

    test "the preview rejects writing" do
      if Arquivo.static? then return end

      with_site("simple_site") do |notebook|
        host! Arquivo.preview_host
        entry = notebook.entries.find_by!(identifier: "2021/should-just-work")

        post "/filipamv/#{notebook}/", params: { entry: { body: "written from the preview" } }
        assert_response :not_found
        assert_nil notebook.entries.find_by(body: "written from the preview")

        patch "/filipamv/#{notebook}/#{entry.identifier}", params: { entry: { body: "changed from the preview" } }
        assert_response :not_found
        delete "/filipamv/#{notebook}/#{entry.identifier}"
        assert_response :not_found
        assert_equal entry.body, entry.reload.body

        put "/filipamv/#{notebook}/update", params: { colours: { "red" => "on" } }
        assert_response :not_found
        post "/filipamv/#{notebook}/settings/add_calendar", params: { calendar_import: { title: "x", url: "https://example.com/c.ics" } }
        assert_response :not_found
      end
    end

    test "a missing entry is a 404 on the preview, not an invitation to write it" do
      if Arquivo.static? then return end

      with_site("simple_site") do |notebook|
        host! Arquivo.preview_host

        assert_raises(ActiveRecord::RecordNotFound) do
          get "/filipamv/#{notebook}/not-yet-written.html"
        end
      end
    end

    test "a site's pages answer on both hosts" do
      if Arquivo.static? then return end

      with_site("simple_site_with_contacts_and_tags") do |notebook|
        tag = notebook.tags.first.name.delete_prefix("#")

        [Arquivo.preview_host, "www.example.com"].each do |host|
          host! host
          ["archive", "atom.xml", "tags", "tags/#{tag}", "tags/#{tag}/atom.xml", "hidden_entries"].each do |page|
            get "/filipamv/#{notebook}/#{page}"
            assert_response :success, "#{host}: #{page}"
          end
        end
      end
    end

    test "each notebook previews its own entries" do
      if Arquivo.static? then return end

      with_site("simple_site") do |first|
        with_site("simple_site_with_custom_layouts", within: File.dirname(first.import_path)) do |second|
          first.entries.create!(identifier: "only-in-first", body: "# Only in the first", skip_local_sync: true)
          host! Arquivo.preview_host

          get "/filipamv/#{first}/only-in-first.html"
          assert_response :success
          assert_raises(ActiveRecord::RecordNotFound) do
            get "/filipamv/#{second}/only-in-first.html"
          end
        end
      end
    end

    test "root-relative links in an entry point into the notebook, on both hosts" do
      if Arquivo.static? then return end

      with_site("simple_site") do |notebook|
        File.write(File.join(notebook.import_path, "linking.md"), "# Linking\n\n[about](/about.html)\n")

        [Arquivo.preview_host, "www.example.com"].each do |host|
          host! host
          get "/filipamv/#{notebook}/linking.html"
          assert_response :success
          assert_select "a[href='/filipamv/#{notebook}/about.html']", { minimum: 1 }, host
        end
      end
    end

    test "a site's templates link to its root through site_root" do
      if Arquivo.static? then return end

      with_site("simple_site") do |notebook|
        views = File.join(notebook.import_path, ".site/views/timeline")
        FileUtils.mkdir_p(views)
        File.write(File.join(views, "index.html.erb"), %(<a id="home" href="<%= site_root %>">home</a>))

        host! Arquivo.preview_host
        get "/filipamv/#{notebook}/"
        assert_select "a#home[href='/filipamv/#{notebook}/']"
      end
    end

    test "an export's feed links to the published site; the preview's to the preview" do
      if Arquivo.static? then return end

      with_site("simple_site_with_stylesheets_and_config") do |notebook|
        File.write(File.join(notebook.import_path, "linking.md"), "# Linking\n\n[about](/about.html) #linked\n")
        # An export doesn't reload; it crawls what was imported before it began.
        StaticSiteReloader.refresh!(notebook.import_path)
        host! Arquivo.preview_host

        get "/filipamv/#{notebook}/atom.xml", headers: { "X-Arquivo-Export" => "1" }
        assert_response :success
        assert_includes response.body, %(href="http://example.okayfail.com/linking.html")
        assert_includes response.body, %(href="/about.html")
        assert_includes response.body, %(href="/tags/linked")
        refute_includes response.body, "/filipamv/#{notebook}"

        get "/filipamv/#{notebook}/atom.xml"
        assert_includes response.body, %(href="http://#{Arquivo.preview_host}/filipamv/#{notebook}/linking.html")
        assert_includes response.body, %(href="/filipamv/#{notebook}/about.html")
      end
    end

    test "a file in a files/ folder next to a post is served at its path, on both hosts" do
      if Arquivo.static? then return end

      with_site("simple_site") do |notebook|
        folder = File.join(notebook.import_path, "2021/should-just-work/files")
        FileUtils.mkdir_p(folder)
        File.write(File.join(folder, "photo.jpg"), "jpeg bytes")
        StaticSiteReloader.refresh!(notebook.import_path)

        [Arquivo.preview_host, "www.example.com"].each do |host|
          host! host
          get "/filipamv/#{notebook}/2021/should-just-work/files/photo.jpg"
          assert_response :success, host
          assert_equal "jpeg bytes", response.body
        end
      end
    end

    test "an export's feed leaves every root-relative link in its content as published" do
      if Arquivo.static? then return end

      with_site("simple_site_with_stylesheets_and_config") do |notebook|
        notebook.settings.set("sanitize", false)
        File.write(File.join(notebook.import_path, "video.md"), %(# Video\n\n<video poster="/poster.jpg" src="/clip.mp4"></video>\n))
        StaticSiteReloader.refresh!(notebook.import_path)
        host! Arquivo.preview_host

        get "/filipamv/#{notebook}/atom.xml", headers: { "X-Arquivo-Export" => "1" }

        assert_includes response.body, %(poster="/poster.jpg")
        assert_includes response.body, %(src="/clip.mp4")
      end
    end

    # Copies a site fixture to a temporary folder and imports it the way
    # `bin/start-static server` does, so a test can change its files.
    def with_site(fixture, within: nil)
      run = lambda do |tmpdir|
        import_path = File.join(tmpdir, fixture)
        FileUtils.cp_r(File.join(Rails.root, "test/fixtures/static_sites", fixture), import_path)
        StaticSiteReloader.refresh!(import_path)
        yield Notebook.find_by!(import_path: import_path)
      end

      if within
        run.call(within)
      else
        enable_local_sync { |tmpdir| run.call(tmpdir) }
      end
    end
  end
end
