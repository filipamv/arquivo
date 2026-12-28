class ApplicationController < ActionController::Base
  include UrlHelper
  before_action :current_notebook, :current_nwo, :check_imports, :resync_with_remotes
  before_action :serve_only_site_pages, :live_reload_notebook, :prepend_site_views, if: :site_request?
  around_action :set_time_zone
  after_action :publish_absolute_urls, if: :export_request?
  helper_method :site_request?, :export_request?, :site_root, :prefix_root_links

  # The pages a site has. On the preview host every other action is a 404, so
  # the preview stays read-only, and an action added later is unavailable
  # there until it's added here.
  SITE_PAGES = %w[
    timeline#index timeline#archive timeline#feed
    timeline#tags timeline#tag timeline#tag_feed
    timeline#contacts timeline#contact timeline#contact_feed
    timeline#hidden_entries
    entries#show entries#files
  ].to_set.freeze

  # A request on the preview host shows the notebook as its site: with the
  # site's templates, read-only. The same paths on the app's host show the
  # app. This is consulted only here, in EntriesController (a missing entry
  # is a 404 rather than an invitation to write it) and in
  # TimelineController#timeline_entries.
  def site_request?
    request.host == Arquivo.preview_host
  end

  # A site's export crawls its preview with this header (see bin/start-static).
  def export_request?
    site_request? && request.headers["X-Arquivo-Export"].present?
  end

  # Where a site's pages start. Sites' templates link to their root through
  # this rather than "/", because the preview serves a site under its
  # notebook's path. Static mode serves a site at the root.
  def site_root
    if Arquivo.static?
      "/"
    else
      "/#{current_notebook.owner}/#{current_notebook}/"
    end
  end

  # Sites' templates print some HTML themselves, such as a summary from a
  # post's front matter, outside the renderer that points an entry's
  # root-relative links into its notebook; this does the same for it.
  def prefix_root_links(html)
    if Arquivo.static?
      html.to_s.html_safe
    else
      PipelineFilter::LinkRelativizer.prefix_links_in(html, current_notebook).html_safe
    end
  end

  private

  def default_url_options
    if site_request? && current_notebook
      # Sites' templates call route helpers with positional arguments, such
      # as tag_feed_path("art"), which only fill :query if :owner and
      # :notebook are already given.
      options = { owner: current_notebook.owner.to_s, notebook: current_notebook.to_s }

      # Absolute URLs (feeds, og:image) in an export point at the published
      # site; :site settings come from .site/config.yaml. The port is passed
      # so that Rails doesn't take the request's.
      if export_request?
        options.merge!(host: current_notebook.settings.get(:host), port: current_notebook.settings.get(:port))
      end

      options
    else
      {}
    end
  end

  # An export saves the site from its notebook's path, and wget makes the
  # links in pages relative to it. What wget leaves alone keeps the
  # notebook's path, but the published site starts at its root, so that
  # path comes out of:
  # - absolute URLs, such as feeds' links and og:image (the published host,
  #   then the notebook's path);
  # - root-relative links in feeds, which wget doesn't rewrite.
  def publish_absolute_urls
    # Files are served as they are (see EntriesController#serve_blob), streamed.
    return if response_body.is_a?(Rack::Files::Iterator)
    return unless response.media_type.to_s.match?(/html|xml/)

    site_url = timeline_url.chomp("/")
    published_root = URI.join(site_url, "/").to_s
    body = response.body.gsub(%r{#{Regexp.escape(site_url)}(?:/|(?=["'<\s&]))}, published_root)
    if response.media_type.to_s.include?("xml")
      # Wherever a URL starts: after a quote, or after a comma or space as in
      # srcset.
      body = body.gsub(%r{(?<=["'\s,])#{Regexp.escape(site_root)}}, "/")
    end
    response.body = body
  end

  def serve_only_site_pages
    head :not_found unless SITE_PAGES.include?("#{controller_path}##{action_name}")
  end

  # While previewing, bring a notebook imported from a folder up to date with
  # the folder before each request, so edits show on the next refresh. An
  # export imports the folder once, before it crawls.
  def live_reload_notebook
    if current_notebook&.import_path && !export_request?
      StaticSiteReloader.refresh!(current_notebook.import_path)
    end
  end

  # Arquivo's default site templates live in app/views/static_site, and a
  # notebook's own in its .site/views; both take precedence over the app's.
  def prepend_site_views
    prepend_view_path File.join(Rails.root, "app/views/static_site")
    if current_notebook&.import_path
      prepend_view_path File.join(current_notebook.import_path, ".site/views")
    end
  end

  def check_imports
    return if site_request?

    # don't do this too often?
    # feels silly to run the sql query on EVERY request, you know?
    last_checked_at = session[:checked_imports_at]
    if last_checked_at.nil? || last_checked_at < 6.hours.ago
      if CalendarImport.due_for_processing?
        UpdateCalendarsJob.perform_later
      end
      session[:checked_imports_at] = Time.current
    end
  end

  def resync_with_remotes
    return if site_request?

    last_checked_at = session[:synced_remotes_at]
    if last_checked_at.nil? || last_checked_at < 15.minutes.ago
      PullAllFromGit.perform_later unless Arquivo.static?
    end
    session[:synced_remotes_at] = Time.current
  end

  # def push_up
  #   last_pushed_at = session[:last_pushed_up_at]
  #
  #   if last_pushed_at.nil? || last_pushed_at < 1.hour.ago
  #     PushToGitJob.perform_later
  #   end
  # end

  # Sites render in their own time zone (.site/config.yaml's time_zone),
  # UTC unless set, as static mode does; the app in the user's.
  def set_time_zone(&block)
    zone = site_request? ? (current_notebook&.settings&.get(:time_zone) || "UTC") : User.tz
    Time.use_zone(zone, &block)
  end

  def current_user
    @current_owner ||= User.current
  end

  def current_nwo
    @current_nwo ||= "#{current_user}/#{current_notebook}"
  end

  # TODO: i feel like this method could be simplified / some of its concerns
  # could be shifted to the `redirect_to_notebook` controller method
  def current_notebook
    if defined?(@current_notebook)
      return @current_notebook
    end

    # if this is a brand new system, then there are no notebooks to set.
    # i don't like this but i think this will have to do for now.
    if !Notebook.any?
      return nil
    end

    # remember the last notebook we were on, so we can redirect to it
    # if we're visiting the root route
    notebook_name = nil
    if Arquivo.static?
      notebook_name = ENV["notebook_name"] || Notebook.first.name
    else
      notebook_name = ENV["notebook_name"] || params[:notebook] || session[:notebook_name]
    end

    if notebook_name
      @current_notebook = current_user.notebooks.find_by!(name: notebook_name)
      session[:notebook_name] = notebook_name
    else
      @current_notebook = nil
    end
  end
end
