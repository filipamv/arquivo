require 'html/pipeline'

# Sites' content links to its own pages from the site's root (/about.html,
# /img/photo.jpg), but Arquivo serves a notebook's pages under
# /:owner/:notebook, in the app and in the site preview alike. This prefixes
# those links with the notebook's name-with-owner path (its nwo prefix), so
# that they work in both; a site's
# export saves the site from that path and gets them back as they were (see
# ApplicationController#publish_absolute_urls). Static mode serves sites at
# the root, so it leaves links alone.
class PipelineFilter::NwoPrefixFilter < HTML::Pipeline::Filter
  ATTRIBUTES = {
    "a" => ["href"],
    "link" => ["href"],
    "img" => ["src", "srcset"],
    "source" => ["src", "srcset"],
    "video" => ["src", "poster"],
    "audio" => ["src"],
    "track" => ["src"],
    "script" => ["src"],
    "iframe" => ["src"],
    "embed" => ["src"],
    "object" => ["data"],
    "form" => ["action"],
  }.freeze

  def call
    return doc if Arquivo.static?

    prefix = notebook_prefix
    return doc if prefix.nil?

    ATTRIBUTES.each do |element, attributes|
      attributes.each do |attribute|
        doc.css("#{element}[#{attribute}]").each do |node|
          node[attribute] = self.class.prefix_value(attribute, node[attribute], prefix)
        end
      end
    end

    doc
  end

  LINK_ATTRIBUTE_IN_HTML = /(\s(?:#{ATTRIBUTES.values.flatten.uniq.join("|")})\s*=\s*)(["'])(.*?)\2/i

  # The same for HTML that templates print themselves, outside the pipeline,
  # such as a summary from a post's front matter. Only the attribute values
  # change: reparsing the HTML would also rewrite the rest of it (entities
  # such as &mdash; would come back as characters).
  def self.add_nwo_prefixes(html, notebook)
    prefix = "/#{notebook.owner}/#{notebook}"
    html.to_s.gsub(LINK_ATTRIBUTE_IN_HTML) do
      "#{$1}#{$2}#{prefix_value($1.strip.delete_suffix("=").strip.downcase, $3, prefix)}#{$2}"
    end
  end

  def self.prefix_value(attribute, value, prefix)
    if attribute == "srcset"
      prefix_srcset(value, prefix)
    else
      prefix_url(value, prefix)
    end
  end

  # Root-relative only: not "//host/path" (another site); not a link into
  # one of the owner's notebooks, which is how the app links between
  # notebooks, and how links from route helpers in ERB entries and the other
  # filters already look; and not ActiveStorage's /_/ paths.
  def self.prefix_url(url, prefix)
    return url unless url.start_with?("/") && !url.start_with?("//")

    owner = prefix.split("/")[1]
    return url if url == "/#{owner}" || url.start_with?("/#{owner}/", "/_/")

    "#{prefix}#{url}"
  end

  # "a.jpg 1x, /b.jpg 2x": each candidate's URL is prefixed on its own.
  def self.prefix_srcset(srcset, prefix)
    srcset.split(",").map do |candidate|
      url, descriptor = candidate.strip.split(/\s+/, 2)
      [prefix_url(url, prefix), descriptor].compact.join(" ")
    end.join(", ")
  end

  private

  def notebook_prefix
    notebook = context[:entry]&.parent_notebook
    "/#{notebook.owner}/#{notebook}" if notebook
  end
end
