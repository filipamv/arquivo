# Build or preview a site from a folder of files; see bin/start-static, which
# mounts the folder at STATIC_INPUT_PATH and the output at STATIC_OUTPUT_PATH.
namespace :static do
  input_path = -> { ENV["STATIC_INPUT_PATH"] || "/static-input" }

  # The site's preview, where the notebook imported from the input folder is
  # shown as its site (see ApplicationController#preview_request?), on the
  # server's port: 3000 inside the container, PREVIEW_PORT outside it.
  preview_url = lambda do |port|
    notebook = Notebook.find_by!(import_path: input_path.call)
    "http://#{Arquivo.preview_host}:#{port}/#{notebook.owner}/#{notebook}/"
  end

  desc 'Import the input folder into a notebook'
  task :import => :environment do
    SyncFromDisk.new(input_path.call).import!
  end

  desc 'Import what changed in the input folder since the last refresh (everything, the first time)'
  task :refresh => :environment do
    StaticSiteReloader.refresh!(input_path.call)
    puts "Previewing the site at #{preview_url.call(ENV.fetch("PREVIEW_PORT", "3000"))}"
  end

  desc "Save the site, crawled from its preview, in the output folder"
  task :generate => :environment do
    root = preview_url.call(3000)
    output_path = ENV["STATIC_OUTPUT_PATH"] || "/output"
    FileUtils.mkdir_p(output_path)

    # The header marks the crawl as an export, which doesn't reload the folder
    # and points absolute URLs at the published site. --cut-dirs=2 drops the
    # /<owner>/<notebook> the preview serves the site under, so the output
    # starts at the site's root; --convert-links makes links in pages relative.
    # hidden_entries lists the hidden entries nothing links to.
    command = ["wget", "--header", "X-Arquivo-Export: 1", "--domains", Arquivo.preview_host,
               "--retry-connrefused", "--recursive", "--page-requisites", "--html-extension",
               "--convert-links", "--no-host-directories", "--cut-dirs=2", root, "#{root}hidden_entries"]
    Dir.chdir(output_path) do
      puts command.join(" ")
      # wget exits non-zero when any link is broken; the output is still the
      # site, and its log says which links failed.
      system(*command) || puts("wget exited with #{$?.exitstatus}")
      FileUtils.rm_rf(Dir["hidden_entries*"])
    end
  end
end
