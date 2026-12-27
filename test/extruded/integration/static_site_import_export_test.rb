require 'test_helper'

module Extruded
  class StaticSiteImportExportTest < ActionDispatch::IntegrationTest
    test "while previewing, an edited file shows on the next request" do
      if !Arquivo.static?
        puts "Not in static mode. Try again, with STATIC_PLS=true"
        return
      end

      with_reloadable_copy("simple_site") do |import_path|
        file = File.join(import_path, "2021/should-just-work.html")
        File.write(file, File.read(file).sub("Things should Just Work.", "Things should reload."))
        move_mtime_forward(file)

        get "/2021/should-just-work.html"
        assert_select "h1", text: "Things should reload."
      end
    end

    test "while previewing, an added file shows on the next request" do
      if !Arquivo.static?
        puts "Not in static mode. Try again, with STATIC_PLS=true"
        return
      end

      with_reloadable_copy("simple_site") do |import_path|
        File.write(File.join(import_path, "2021/brand-new.md"), "# A brand new post\n\nHello.\n")

        get "/2021/brand-new.html"
        assert_response 200
        assert_select "h1", text: "A brand new post"
      end
    end

    test "while previewing, a deleted file's page is gone on the next request" do
      if !Arquivo.static?
        puts "Not in static mode. Try again, with STATIC_PLS=true"
        return
      end

      with_reloadable_copy("simple_site") do |import_path|
        File.delete(File.join(import_path, "2021/should-just-work.html"))

        # Outside tests, a missing entry renders as a 404.
        assert_raises(ActiveRecord::RecordNotFound) do
          get "/2021/should-just-work.html"
        end
      end
    end

    test "while previewing, an edited stylesheet partial is compiled on the next request" do
      if !Arquivo.static?
        puts "Not in static mode. Try again, with STATIC_PLS=true"
        return
      end

      with_reloadable_copy("simple_site_with_stylesheets") do |import_path|
        partial = File.join(import_path, "stylesheets/clearfix.scss")
        File.write(partial, File.read(partial) + "\n.reloaded-marker { color: red; }\n")
        move_mtime_forward(partial)

        get "/stylesheets/application.css"
        assert_includes response.body, ".reloaded-marker"
      end
    end

    test "without STATIC_RELOAD, an edited file doesn't show" do
      if !Arquivo.static?
        puts "Not in static mode. Try again, with STATIC_PLS=true"
        return
      end

      with_reloadable_copy("simple_site") do |import_path|
        ENV.delete("STATIC_RELOAD")
        file = File.join(import_path, "2021/should-just-work.html")
        File.write(file, File.read(file).sub("Things should Just Work.", "Things should reload."))
        move_mtime_forward(file)

        get "/2021/should-just-work.html"
        assert_select "h1", text: "Things should Just Work."
      end
    end

    # Imports a copy of a fixture the way `bin/start-static server` does, then
    # turns live reload on, so a test can change the copy's files.
    def with_reloadable_copy(fixture)
      enable_local_sync do |tmpdir|
        import_path = File.join(tmpdir, fixture)
        FileUtils.cp_r(File.join(Rails.root, "test/fixtures/static_sites", fixture), import_path)
        StaticSiteReloader.refresh!(import_path)

        begin
          ENV["STATIC_RELOAD"] = "1"
          yield import_path
        ensure
          ENV.delete("STATIC_RELOAD")
        end
      end
    end

    # An edit within the same clock tick as the import could keep the mtime.
    def move_mtime_forward(path)
      later = Time.now + 60
      File.utime(later, later, path)
    end
  end
end
