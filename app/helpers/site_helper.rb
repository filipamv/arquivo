# Helpers for sites' templates (.site/views, app/views/static_site).
module SiteHelper
  # Sites' templates print some HTML themselves, such as a summary from a
  # post's front matter, outside the renderer whose NwoPrefixFilter points
  # an entry's root-relative links into its notebook; this does the same.
  def add_nwo_prefixes(html)
    if Arquivo.static?
      html.to_s.html_safe
    else
      PipelineFilter::NwoPrefixFilter.add_nwo_prefixes(html, @current_notebook).html_safe
    end
  end
end
