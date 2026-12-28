class TimelineController < ApplicationController
  def redirect_to_notebook
    notebook = current_notebook || current_user.notebooks.first

    if notebook
      redirect_to timeline_path(notebook)
    else
      redirect_to new_notebook_path(setup: true)
    end
  end

  def index
    @title = "Timeline"

    @all_entries = timeline_entries.paginate(page: params[:page])

    @entries = @all_entries.group_by do |e|
      e.occurred_date
    end

    # Sites' timeline templates show this entry, when there is one.
    @colophon = current_notebook.entries.find_by(identifier: "colophon")
  end

  def archive
    @title = "Archive"
    @all_entries = timeline_entries.paginate(page: params[:page])
    @entries = @all_entries.group_by(&:occurred_date)
  end

  def feed
    @all_entries = timeline_entries.limit(10)

    @feed_root_url = timeline_url
    @feed_id = timeline_feed_url
    @feed_title = current_notebook.settings.get(:title)
    @feed_updated_at = @all_entries.first&.occurred_at
    @author_name = current_notebook.settings.get(:author_name)

    render :atom
  end

  def hidden_entries
    @entries = current_notebook.entries.hidden.order(occurred_at: :asc).paginate(page: params[:page])
  end

  def search
    @search_query = params[:query]
    search = Search.new(current_notebook)

    @title = "Search for #{@search_query}"

    if @search_query.present?
      @all_entries = search.
        find(query: @search_query).paginate(page: params[:page])

      @entries = @all_entries.group_by do |e|
        e.occurred_date
      end

      @display_todos_only = !!@search_query.index("only:todo")

      @search_tokens = search.tokens

      render :index
    else
      redirect_to timeline_path(current_notebook)
    end
  end

  # Hashtags and mentions link to these pages (see HashtagFilter and
  # MentionFilter), on the app's host and in a site's export alike.
  def tags
    @title = "Tags"
    @tags = current_notebook.tags.order(:name)
  end

  def tag
    @search_query = "##{params[:query]}"
    @title = @search_query
    find_tagged_entries(@search_query)
    @has_todo = false
  end

  def tag_feed
    @search_query = "##{params[:query]}"
    find_tagged_entries(@search_query)

    @feed_root_url = tag_url(query: params[:query], format: :html)
    @feed_id = tag_feed_url(query: params[:query])
    @feed_title = current_notebook.settings.get(:title) + " (feed for #{@search_query})"
    @feed_updated_at = @all_entries.first&.occurred_at
    @author_name = current_notebook.settings.get(:author_name)

    render :atom
  end

  def contacts
    @title = "Contacts"
    @contacts = current_notebook.contacts.order(:name)
  end

  def contact
    @search_query = "@#{params[:query]}"
    @title = @search_query
    find_contact_entries(params[:query])
    @has_todo = false
  end

  def contact_feed
    @search_query = "@#{params[:query]}"
    search_for_contact(@search_query)

    @feed_root_url = contact_url(query: params[:query], format: :html)
    @feed_id = contact_feed_url(query: params[:query])
    @feed_title = current_notebook.settings.get(:title) + " (feed for #{@search_query})"
    @feed_updated_at = @all_entries.first&.occurred_at
    @author_name = current_notebook.settings.get(:author_name)

    render :atom
  end

  def save_search
    SavedSearch.transaction do
      saved_search = current_notebook.saved_searches.find_by(name: saved_search_params[:name])
      if saved_search
        saved_search.update(saved_search_params)
      else
        current_notebook.saved_searches.create(saved_search_params)
      end
    end

    redirect_to search_path(current_notebook, query: params[:saved_search][:query])
  end

  def delete_saved_search
    saved_search =current_notebook.saved_searches.find(params[:id])

    if saved_search
      saved_search.destroy
    end

    redirect_to timeline_path(current_notebook)
  end

  def saved_search_params
    params.require(:saved_search).permit(:name, :query, :octicon)
  end

  private

  # The app's timeline lists notes up to today; a site's lists every visible
  # entry, as static mode did, because a post dated today didn't show
  # otherwise. Kept apart for now until it's decided what a timeline lists;
  # see plans/2026-12-27-replace-static-mode-with-a-site-preview.
  def timeline_entries
    if site_request?
      current_notebook.entries.visible.order(occurred_at: :desc)
    else
      Entry.for_notebook(current_notebook).notes.visible.hitherto.order(occurred_at: :desc)
    end
  end

  def search_for_contact(query)
    search = Search.new(current_notebook)
    @all_entries = search.find(query: query).paginate(page: params[:page])
    @entries = @all_entries.group_by(&:occurred_date)
    @search_tokens = search.tokens
  end

  # A search for "#art" matches any body containing it, "#artist" included,
  # so a tag's page goes through the tags association instead.
  def find_tagged_entries(tag)
    @all_entries = current_notebook.entries.joins(:tags).where("tags.name" => tag).order(occurred_at: :desc).paginate(page: params[:page])
    @entries = @all_entries.group_by(&:occurred_date)
  end

  # Likewise for contacts: "@ana" would also match "@anabel".
  def find_contact_entries(name)
    @all_entries = current_notebook.entries.joins(:contacts).where("contacts.name" => name).order(occurred_at: :desc).paginate(page: params[:page])
    @entries = @all_entries.group_by(&:occurred_date)
  end
end
