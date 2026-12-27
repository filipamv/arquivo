atom_feed(id: @feed_id, root_url: @feed_root_url, url: @feed_id) do |feed|
  feed.title(@feed_title)
  feed.updated(@feed_updated_at)
  feed.author do |author|
    author.name(@author_name)
  end

  @all_entries.each do |post|
    # Passed by keyword so that the owner and notebook come from the request.
    post_url = entry_url(id: post.to_param, format: :html)
    feed.entry(post, {published: post.occurred_at, id: post_url, url: post_url}) do |entry|
      entry.title(post.subject)
      entry.content(EntryRenderer.new(post).to_html, type: 'html')

      # ideally, grab author from entries
    end
  end
end
