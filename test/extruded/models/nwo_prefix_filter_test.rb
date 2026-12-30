require 'test_helper'

module Extruded
  class NwoPrefixFilterTest < ActiveSupport::TestCase
    setup do
      @notebook = Notebook.create!(name: "site")
      @entry = @notebook.entries.create!(body: "")
    end

    def render(html)
      EntryRenderer.new(@entry, sanitize: false).render_html(html)
    end

    test "prefixes root-relative links with the notebook's path" do
      if Arquivo.static? then return end

      html = render(%(<a href="/about.html">a</a> <img src="/img/a.jpg" srcset="/img/a.jpg 1x, /img/a@2x.jpg 2x">))

      assert_includes html, %(href="/filipamv/site/about.html")
      assert_includes html, %(src="/filipamv/site/img/a.jpg")
      assert_includes html, %(srcset="/filipamv/site/img/a.jpg 1x, /filipamv/site/img/a@2x.jpg 2x")
    end

    test "leaves links to other sites, into the owner's notebooks, and to ActiveStorage alone" do
      if Arquivo.static? then return end

      links = ["//cdn.example.com/a.js", "https://example.com/a", "/filipamv/journal/2021/entry", "/filipamv/site/about.html", "/_/blobs/abc/a.jpg", "relative.html", "#anchor"]
      html = render(links.map { |l| %(<a href="#{l}">x</a>) }.join)

      links.each { |link| assert_includes html, %(href="#{link}") }
    end

    test "prefixes links in HTML a template prints itself, leaving the rest as written" do
      if Arquivo.static? then return end

      html = %(An op-ed &mdash; <a href="/2018/post.html">paper</a>, <a href='https://example.com/x'>x</a>)

      assert_equal %(An op-ed &mdash; <a href="/filipamv/site/2018/post.html">paper</a>, <a href='https://example.com/x'>x</a>),
                   PipelineFilter::NwoPrefixFilter.add_nwo_prefixes(html, @notebook)
    end
  end
end
