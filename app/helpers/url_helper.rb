module UrlHelper
  RailsUrlHelpers = Rails.application.routes.url_helpers

  def self.notebook_params(notebook)
    {
      owner: notebook.owner,
      notebook: notebook
    }
  end

  def self.entry_params(entry)
    notebook_params(entry.parent_notebook)
  end

  ["threaded_entry", "entry", "edit_entry"].each do |name|
    name_with_path = "#{name}_path".to_sym
    define_method name_with_path do |entry, opts = {}|
      these_opts = opts.merge(UrlHelper.entry_params(entry))
      # A site's export saves each page it crawls as a file, so links to
      # pages end in .html, and a page has the same path in the app.
      if name != "edit_entry" && entry.append_html_extension?
        these_opts = these_opts.reverse_merge(format: "html")
      end
      RailsUrlHelpers.send(name_with_path, entry, these_opts)
    end
  end

  ["new_entry", "timeline", "settings", "search", "calendar", "calendar_weekly"].each do |name|
    name_with_path = "#{name}_path".to_sym
    define_method name_with_path do |notebook, opts = {}|
      RailsUrlHelpers.send(name_with_path, opts.merge(UrlHelper.notebook_params(notebook)))
    end
  end

  def copy_entry_path(entry, target_notebook, opts = {})
    RailsUrlHelpers.copy_entry_path(entry, target_notebook, opts.merge(UrlHelper.notebook_params(entry.parent_notebook)))
  end

  def calendar_daily_path(date, notebook, opts = {})
    RailsUrlHelpers.calendar_daily_path(date, opts.merge(UrlHelper.notebook_params(notebook)))
  end
end
