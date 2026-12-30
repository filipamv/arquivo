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
      # The entry's title is its subject, its first heading; leave that out
      # of the content so feed readers don't show it twice.
      entry.content(EntryRenderer.new(post).to_html("body", remove_subject: true), type: 'html')

      # ideally, grab author from entries
    end
  end
end
