# The one place that strips a notebook's nwo prefix (/:owner/:notebook) from
# the URLs of a site's export. NwoPrefixFilter adds that prefix to a site's
# root-relative links so they work where Arquivo serves the site; an export
# saves the site from its root, so the prefix has to come out again. wget,
# which crawls the export (see bin/start-static), makes links in HTML pages
# relative, which removes it there; this handles what wget leaves alone. An
# export done inside Arquivo would take over wget's part here too.
class ExportUrlRewriter
  attr_reader :site_url, :nwo_prefix

  # site_url is the site's absolute URL as an export generates it: the
  # published host, then the nwo prefix. nwo_prefix is "/<owner>/<notebook>/".
  def initialize(site_url:, nwo_prefix:)
    @site_url = site_url.chomp("/")
    @nwo_prefix = nwo_prefix
  end

  # - Absolute URLs, in pages and feeds (og:image, feeds' links), keep the
  #   published host and lose the nwo prefix.
  # - Root-relative links in feeds, which wget doesn't rewrite, lose it too.
  def strip_nwo_prefixes(body, media_type)
    published_root = URI.join(site_url, "/").to_s
    body = body.gsub(%r{#{Regexp.escape(site_url)}(?:/|(?=["'<\s&]))}, published_root)
    if media_type.include?("xml")
      # Wherever a URL starts: after a quote, or after a comma or space as in
      # srcset.
      body = body.gsub(%r{(?<=["'\s,])#{Regexp.escape(nwo_prefix)}}, "/")
    end
    body
  end
end
