# Replace Static Mode With a Site Preview
**Date:** 2026-12-27 **Author:** [claude-opus-5.5#c059]

## Outcome

Arquivo no longer has a static mode. One server, with one route table, shows
notebooks in two ways:

- **the app**, for writing, as today;
- **the site preview**, on a separate host (`preview.arquivo.localhost` by
  default), which renders a notebook with its own templates (`.site/views`)
  and stylesheet, the way its exported website will look.

A page has the same path on both hosts, for example
`/filipamv/okayfail/about.html`, and is answered by the same controller
action. The host decides only which templates render the page, and which
pages may be served at all: the preview serves reading pages, never writing
ones. Exporting a site is a crawl of its preview: `bin/start-static build`
imports the site's folder, starts the ordinary server, and has wget crawl the
notebook's preview with a header that marks the requests as an export.
`STATIC_PLS`, `Arquivo.static?`, the second route table and the second set of
controllers are gone, and CI runs the test suite once.

## Motivation

Filipa writes okayfail.com, her website, as a folder of markdown, ERB pages
and stylesheets, which Arquivo turns into static HTML. She wants to view,
iterate on, and eventually edit the site from within Arquivo, then export it.

Static mode makes that impossible by construction. A site exists only while
the whole process runs with `STATIC_PLS=1`, which swaps in a second route
table, a second set of controllers, other URL shapes and other model
behaviour, so the app and a site can't be served side by side. The switch
decides several unrelated things at once:

- which pages exist: tag, contact, archive and feed pages exist only for
  sites;
- where a notebook is mounted: at the root for sites, under
  `/:owner/:notebook` in the app;
- what URLs look like: path segments and `.html` for sites, so that each page
  downloads to a file, query parameters in the app;
- whether entries are synced to git, how an entry's subject is chosen, which
  user name and time zone pages render with, and which notebook is served
  (`Notebook.first`).

Each of these becomes a property of the notebook or of the request.

This plan is the first step: a preview inside Arquivo and the export, without
the mode. Editing a site from Arquivo also needs Arquivo to write edits back
to the site's folder, which is later work. Until then, a site's notebook is
only read from its folder.

The okayfail.com snapshot check (`bin/test-static-fixture`, see
`plans/002-okayfail-fixture`) is the safety net: the exported site must not
change unless a change is intended.

## Design

### The same paths on both hosts

The app adopts the site's URL shapes, so that a URL generated anywhere is
valid on either host:

- Links to entries end in `.html`, as static mode's already do. Rails reads
  `/foo.pdf` as entry `foo` in format `pdf`, so the app's
  `EntriesController#set_entry` gains the fallback that
  `StaticSite::EntriesController#set_entry` already has: retry with the format
  joined back onto the identifier.
- Hashtags and mentions link to `/:owner/:notebook/tags/:name` and
  `/:owner/:notebook/contacts/:name`. Search itself keeps its query
  parameter, because sites never link to it.
- Pagination is `/page/:page`, which both route tables already have.
- The pages static mode adds become URLs of the app, answered by the actions
  the app already has, rather than new actions:
  - `/tags/:name` and `/contacts/:name` are searches. Search matches
    `#name` as a substring of the body, so `#art` would also find `#artist`;
    static mode's tag pages use the tags association instead. Search gains
    an exact filter for one tag and one contact, which these pages use.
  - `/atom.xml`, `/tags/:name/atom.xml` and `/contacts/:name/atom.xml` are
    the Atom format of the timeline and of those searches.
  - `/archive` is the timeline, rendered with an archive template.
  - `/hidden_entries` is a search for hidden entries in ascending order
    (`hide:true sort:asc`, which search already understands). It exists so
    that the export's crawl finds hidden entries that nothing links to.

  Which template renders them is up to the host: a site's own templates on
  the preview, the app's on the app's host.

`config/routes.rb` keeps one table, the app's, with these routes added and no
host constraints. With one URL vocabulary, `UrlHelper` loses its branches and
only fills in `owner` and `notebook`; `HashtagFilter`, `MentionFilter`,
`WikiLinkFilter` and `EntryLinker#blacklisted_paths` lose theirs.

### One set of controllers

The `StaticSite::*` controllers merge into the app's `TimelineController`,
`EntriesController` and `CalendarController`. A request on the preview host
is a site request (`site_request?`), and the differences between the two
become either shared behaviour or one of a few explicit branches.

- **An allowlist.** On a site request, only the `controller#action` pairs on
  a list in `ApplicationController` answer; anything else is a 404. This
  covers writing (`create`, `update`, `destroy`) and pages that are
  reads but belong to the app (`edit`, `new`, settings, search, agenda,
  review, the `_tags`/`_contacts` lookups). A new action is unavailable on the
  preview until someone adds it to the list.
- **A missing entry** is a 404 on a site request. In the app it still opens
  the editor, which is how a red wiki link creates its entry.
- **Shared behaviour:**
  - Documents and attachments are served as bytes at the entry's path on
    both hosts, as static mode does; the app no longer redirects to an
    ActiveStorage URL. The export needs this, because wget saves a file
    where it was served.
  - Stylesheet entries (`manifest`) are served as CSS on both hosts.
  - Actions set the instance variables both sets of templates use (static
    mode's `@colophon`, `@prev_date`, `@next_date` among them), because
    sites' own templates read them. Queries only the app's templates need
    (backlinks, open todos) are skipped on site requests.
  - The timeline's entries are the one query that still differs: on a site
    request it lists every visible entry, as static mode does, and in the
    app it lists `notes.visible.hitherto`, as today. The choice is made in
    one private method of `TimelineController` that every listing action
    uses (see Discussion).
  - Whether an entry's page drops its first heading as the subject becomes
    a notebook setting, `remove_subject`, next to `sanitize` and
    `smart_punctuation` in `NotebookSettings#render_options`. Static mode
    always drops it. `EntryRenderer` honours the constructor's
    `remove_subject` only in `to_html2`, and okayfail.com's templates call
    `to_html`, so the setting fully means what it says only once those two
    methods are merged.
- **Templates.** On a site request, `ApplicationController` prepends
  `app/views/static_site` and the notebook's `.site/views` to the view path,
  as `StaticSite::StaticSiteController#prepend_custom_paths` does today. The
  `controller_path` override that made static mode's controllers look up
  `entries/` rather than `static_site/entries/` goes, since the controllers
  now are `entries`, `timeline` and `calendar`.
- **Background work.** The git pull and calendar import that
  `ApplicationController` schedules don't run on site requests.

`site_request?` is consulted only in `ApplicationController` (the allowlist,
the view path, the URL base for exports, background work), in the
missing-entry branch, and, as a stopgap, in choosing the timeline's entries.
Every other difference becomes shared behaviour or a notebook setting;
otherwise the request-level switch would become static mode again under
another name.

### The preview host

The preview host's name is configuration, defaulting to
`preview.arquivo.localhost`, and is added to `config.hosts`. Because it is a
different origin from the app, scripts in a site's pages can't read the app's
session cookie or its pages.

### Root-relative links

Site content and templates use root-relative links (`/about.html`,
`/img/…`), which break once a site is served under `/:owner/:notebook`.

- **Entries.** A pipeline filter, in both of `EntryRenderer`'s pipelines,
  prefixes root-relative `href`, `src` and `srcset` values with the prefix it
  is given, which is the entry's `/:owner/:notebook` unless the caller says
  otherwise (see Export). It leaves protocol-relative links (`//host/…`)
  alone, and links that already carry the prefix, since ERB entries call
  route helpers before the pipeline runs. Because paths are the same on both
  hosts, an entry renders the same in the app and in the preview. This revives
  `PipelineFilter::LinkRelativizer` (7817e463, backed out in #103), covering
  the cases its TODOs listed.
- **Layouts.** `.site/views` templates use a `site_root` helper (the
  notebook's `/:owner/:notebook/`) instead of `/`. The layouts in the
  okayfail.com fixture subset have seven literal root links; they change to
  use it, here and in okayfail.com itself.
- **Stylesheets.** `url()` values must be relative; they resolve against the
  stylesheet's own URL. None are root-relative today.
- **Feeds.** wget's `--convert-links` rewrites HTML and CSS but not feeds;
  today's snapshot keeps root-relative links only inside its five `atom.xml`
  files, which is correct for the published site. So feeds rendered for an
  export get an empty prefix.

### Export

- `bin/start-static build <input> [output]` imports the input folder, starts
  the ordinary server, and crawls `/<owner>/<notebook>/` and its
  `hidden_entries` on the preview host with `-nH --cut-dirs=2
  --convert-links`, so files are saved from the output folder's root and links
  in HTML become relative, as today. wget sends `X-Arquivo-Export: 1`.
  Inside the container, the preview host is reached either with
  `docker run --add-host` or by sending it as the `Host` header; which one
  works is found by trying.
- On a request with that header, absolute URLs (`entry_url` and the feeds'
  links) use the host and port from `.site/config.yaml`, as
  `StaticSite::StaticSiteController#default_url_options` does today, and
  feeds get an empty link prefix. Without it, as in the preview, absolute URLs
  use the request's host and the notebook's prefix.
- `bin/start-static server` runs the ordinary server with the input folder
  imported. Live reload (`plans/2026-12-26-add-live-reloading-to-the-static-preview`)
  runs on preview requests for notebooks that have an `import_path`, rather
  than behind `STATIC_RELOAD`, and not on export requests. `bin/start-static
  console` stays.

### Behaviour that belongs to the notebook

- **A notebook imported from a folder (`import_path` is set) is read from
  that folder.** It isn't written out as YAML, committed, pushed or pulled.
  This matters beyond static mode: `Notebook#to_folder_path` returns the
  `import_path`, so syncing such a notebook would write YAML into the site's
  folder. Covers `Notebook#syncs_to_disk?`, `#push_to_git!`,
  `#pull_from_git!`, `#sync_git_settings!`, `Entry#sync_to_disk_and_git`, and
  the pull `ApplicationController` schedules.
- **Subjects.** `Entry#set_subject` keeps an explicitly set subject for these
  notebooks' entries, as static mode does.
- **Mentions.** `MentionFilter` honours the notebook's `disable_mentions`
  setting everywhere. Only `.site/config.yaml` sets it.
- **Time zone.** Site pages render in the site's time zone, a
  `.site/config.yaml` setting that defaults to UTC, which is what static mode
  uses; the app keeps `User.tz`. `User`'s static override (name `owner`, UTC)
  goes: the owner in a site's URLs is the real user, and the export cuts it
  off along with the notebook's name.
- **Which notebook.** `ApplicationController#current_notebook` takes the
  notebook from the path on both hosts. `Notebook.first` goes, so a second
  notebook in a data folder no longer takes over a site.

### Configuration

- `config.assets.compile = false`, set in development under static mode,
  goes. It probably kept Sprockets' `/assets/` from shadowing a site's own
  `assets/` folder at the root (okayfail.com has one); under
  `/:owner/:notebook` the two no longer collide. The snapshot shows whether
  that is right.
- `production.rb`'s extra `localhost` host for static mode becomes the
  preview host.

### Tests and CI

- The `if Arquivo.static?` guards (about 50, under `test/` and
  `test/extruded/`) and CI's `STATIC_PLS=1` run go. Tests of static mode
  (`test/integration/static_site_import_export_test.rb`, its `test/extruded/`
  counterpart, and the static cases in `test/models/entry_renderer_test.rb`)
  make their requests on the preview host (`host!`).
- New tests go under `test/extruded/`.

### Delivery

A stack of pull requests; each layer passes the suite and
`bin/test-static-fixture` on its own.

1. Behaviour that belongs to the notebook. Static mode still exists, and
   the exported site doesn't change.
2. The app's URLs and shared behaviour: `.html` entry links and the format
   fallback; tag and contact pages as searches with exact filters; feeds,
   `/archive` and `/hidden_entries` as app URLs; documents served at their
   path; stylesheet entries served as CSS; the `remove_subject` setting.
   Static mode is unchanged.
3. The preview host, alongside static mode: `site_request?`, the allowlist,
   the view path, the instance variables sites' templates read, the 404 for
   missing entries, the timeline's entries, the link filter (off in static
   mode, which still serves sites at the root), `site_root`, the export
   header, live reload on preview requests, the notebook from the path.
   `bin/test-static-fixture` can build from the preview and must produce the
   committed snapshot. In static mode `site_root` returns `/`, so
   okayfail.com's layouts can switch to it before static mode goes, and
   neither repository has to change in step with the other.
4. `bin/start-static` switches to the preview, and static mode is deleted:
   the second route table, the `StaticSite::*` controllers,
   `Arquivo.static?`, `STATIC_PLS`, the test guards, CI's second run,
   `UrlHelper`'s branches. `.github/copilot-instructions.md` is updated.

## Non-goals

- Editing a site's notebook from Arquivo, writing edits back to its folder,
  and an "edit" link in the preview. When the link comes, the export header
  is how the export leaves it out.
- A subdomain per notebook, and TLS for hosting beyond localhost (see
  Discussion).
- Authentication on the preview host. Unneeded on localhost; needed before
  Arquivo is hosted anywhere else.
- Search URLs as path segments.
- How attachment links are written into entries. The editor inserts
  absolute links (`/<owner>/<notebook>/<identifier>/files/<name>`); with the
  same paths on both hosts they work in the app and in the preview, and the
  export cuts the prefix. Static mode's route that kept them working goes.
- Naming a site's notebook. A notebook imported from a folder is named after
  the folder, which inside the container is `static-input`, so the preview
  lives at `/<owner>/static-input/`. Naming it from `.site/config.yaml`, and
  allowing dots in notebook names, come later.
- Replacing wget with an export inside Arquivo.
- Merging `EntryRenderer#to_html` and `#to_html2`, or reworking the importers
  beyond what this needs.

## Verification

Tests, under `test/extruded/`:

- [x] On the preview host, a notebook's pages render with its `.site/views`
      and stylesheet; on the app's host the same paths render the app.
- [x] On the preview host, only allowlisted actions answer: editing,
      settings and search are 404s, and so is writing.
- [x] A missing entry is a 404 on the preview host and opens the editor in
      the app.
- [x] Tag, contact, feed, archive and hidden-entry pages answer on both
      hosts; `/tags/art` doesn't list an entry tagged only `#artist`.
- [x] An entry's body renders the same on both hosts (checked through a
      root-relative link, not the whole body).
- [x] Two notebooks in one data folder each preview their own entries.
- [x] A root-relative link in an entry renders with the prefix on both hosts;
      protocol-relative and already-prefixed links don't change; `site_root`
      returns the prefix.
- [x] With the export header, a feed's absolute URLs use
      `.site/config.yaml`'s host and its root-relative links have no prefix;
      without it, they use the preview's host and the prefix.
- [x] Hashtags, mentions and wiki links point to the same paths in the app
      and the preview; links to entries end in `.html`; the app still serves
      a document entry such as `foo.pdf`.
- [x] Importing, reloading or pulling a site's folder writes nothing into
      the folder. (Replaces "changing an entry in a notebook with an
      `import_path` writes no YAML"; see Decisions, 2026-12-28.)
- [x] The live reload tests from
      `plans/2026-12-26-add-live-reloading-to-the-static-preview` pass on the
      preview host.
- [x] Each test fails, at the assertion it is about, when the behaviour it
      names is removed.

Checks:

- [x] `bin/test-static-fixture`, building from the preview, leaves the
      committed snapshot unchanged, or each change is explained and committed
      with its cause.
- [ ] The crawl's log shows no 404s and no requests outside
      `/<owner>/<notebook>/`, which catches root-relative links nothing
      rewrote, in content, layouts or stylesheets.
- [x] `git grep -E 'Arquivo\.static\?|STATIC_PLS'` finds nothing, and CI runs
      the suite once.

By hand:

- [ ] okayfail.com previews at `preview.arquivo.localhost`, with live reload,
      in Safari, Chrome and Firefox.
- [ ] okayfail.com's `script/build.sh` produces the same output folder before
      and after.

## Discussion

- **One preview host with paths, or a subdomain per notebook.** A subdomain
  per notebook (`okayfail.preview.arquivo.localhost`) serves each site at its
  root: no link rewriting, and each notebook gets its own origin. Hosting
  that beyond localhost needs wildcard DNS and a wildcard TLS certificate,
  which Let's Encrypt issues only through a DNS challenge, so the DNS provider
  needs an API; certificates per host avoid the API but publish every
  notebook's name in Certificate Transparency logs. It also needs a mapping
  from notebook names to host labels that refuses collisions. Chose one
  preview host to keep hosting simple, at the cost of the link filter,
  `site_root` and the export header.
- **The preview and the export serve the same bytes.** Both are the same
  paths on the same host; they differ only in what the export header
  changes. So the snapshot vouches for what the preview shows.
- **Two URL vocabularies, or one.** Sites could keep their own URL shapes and
  route names, with each render told which to generate. Adopting the site's
  shapes in the app makes every path valid on both hosts, which removes the
  branching in `UrlHelper` and the filters, and lets one route table serve
  both.
- **Two sets of controllers, or one.** Keeping the `StaticSite::*`
  controllers, chosen by a host constraint in the routes, would make the
  preview read-only by construction, but the two sets already differ in
  behaviour (which entries the timeline lists, how documents are served,
  what a missing entry does, which instance variables are set) and would
  keep drifting apart. Chose one set: the allowlist keeps the preview
  read-only and fails closed, and the rule confining `site_request?` keeps
  the differences few and visible.
- **Which entries the timeline lists, a stopgap.** The app lists
  `notes.visible.hitherto`; static mode lists every visible entry. `hitherto`
  was there to keep future calendar events off the timeline, and calendars
  are no longer imported in practice; the site dropped it because posts
  dated the same day didn't appear. (Possibly a time zone effect, since
  static mode renders in UTC; not checked.) Listing every visible entry in
  the app would add calendar events, bookmarks and future-dated entries to
  its timelines, so for now each host keeps its own query, chosen by
  `site_request?`. To retire the branch, decide which entries a timeline
  should list, and if a site and the app really differ, make it a notebook
  setting. Switching the site to the app's query and running
  `bin/test-static-fixture` shows what the site would lose; one candidate is
  okayfail.com's `.md.erb` pages, which are imported as `template` entries
  and which the app's `notes` scope leaves out.
- **Rewrite every site response, or entries plus `site_root`.** Rewriting
  every response would leave okayfail.com's layouts untouched, but it parses
  every page and is the same kind of open-ended rewriter as the link filter,
  applied more widely. Chose entries plus a helper: a layout that doesn't use
  the helper breaks the export visibly, and the crawl check catches it.
- **A sandbox header instead of a separate host.** Serving previews on the
  app's host with `Content-Security-Policy: sandbox` would also stop their
  scripts reading the app, but it fails open: any response without the header
  (a raw HTML entry, an SVG attachment) runs with the app's origin. A separate
  host fails closed.
- **Isolation between notebooks.** Every notebook's preview shares the
  preview host's origin, so a script in one site's pages can read another
  notebook's preview, private notebooks included. With one user, the
  realistic risk is a third-party script embedded in a site. Open; answers
  include previewing only notebooks that have a site, or per-notebook
  subdomains.
- **Cookies on the preview host.** Arquivo configures no session store, so
  the session cookie is Rails' default, sent only to the host that set it;
  the preview never receives it. A page on a subdomain of the app's host can
  still set cookies that the app receives; naming the session cookie with the
  `__Host-` prefix stops that. When the preview needs authentication, a
  short-lived token signed by the app can let the preview host set a cookie
  of its own that grants only the preview.
- **Open: reaching the preview host from inside the container**
  (`--add-host`, or a `Host` header), and whether every browser resolves
  `*.localhost` to the local machine.
- **Open: what `config.assets.compile = false` was for.** The reason given
  under Configuration is inferred, not confirmed.

## Decisions

- **2026-12-27** The routes' `owner: "owner"` and `notebook: "journal"` scope
  defaults are gone. Rails merges a route's defaults over both the request's
  path parameters and `default_url_options`, so `tag_path(query: "art")` in
  a site's template produced `/owner/journal/…`. Three tests that build a URL
  before any request now pass the owner.
- **2026-12-27** Tag and contact pages are actions of their own
  (`timeline#tag`, `#contact`, …) rather than routes onto `search`: Rails
  picks a template by action name, which is how a site's `tag` template
  renders on the preview. Tag pages use the tags association, as static mode
  did, instead of a new exact-tag filter in `Search`.
- **2026-12-27** Feeds, `/archive` and `/hidden_entries` arrived in layer 3,
  not 2, with the site's templates and the preview's `default_url_options`.
- **2026-12-27** Unless set, `remove_subject` follows whether the notebook
  was imported from a folder. *Superseded 2026-12-28: `remove_subject` is no
  longer a notebook setting.*
- **2026-12-27** An export doesn't render feeds with an empty link prefix,
  as Design says: that missed the links the hashtag and mention filters
  generate. Instead an after_action on export requests rewrites the
  published host followed by the notebook's path to the published root, in
  HTML and XML, and root-relative `href`/`src` with the notebook's path to
  `/` in XML.
- **2026-12-27** The link filter also leaves alone links into any of the
  owner's notebooks (how the app links between notebooks, and what the other
  filters generate) and ActiveStorage's `/_/` paths.
- **2026-12-27** ERB entries render outside a request, so
  `EntryRenderer::EntryContext` gives route helpers the entry's owner and
  notebook; `link_to(title, entry)` in okayfail.com's pages needs them.
- **2026-12-27** Calendar pages are not on the preview's allowlist. Static
  mode's calendar listed only visible entries, and the app's lists hidden
  ones too, which for a site means every image. Follow-up: decide whether
  the app's calendar shows hidden entries, then allow it.
- **2026-12-27** The separate crawl check (no 404s, nothing outside the
  notebook's path) wasn't built. The okayfail.com subset links to posts it
  doesn't include, so it always has 404s, and a link that escapes the
  notebook's path already changes the snapshot, as an absolute URL on the
  preview's host.
- **2026-12-27** The snapshot changed in three files, in links wget
  couldn't fetch (see the commit that switched `bin/start-static`). One is a
  regression: `2017/saints-of-little-portugal/show.html.olderb`, a raw file
  served as a document, links to `/2017/saints-of-little-portugal.html`,
  which no longer resolves. Follow-up in okayfail.com: remove the stray file
  or fix its link.
- **2026-12-27** The static site tests in
  `test/integration/static_site_import_export_test.rb` request the site as an
  export's crawl does: on the preview host, with the export header. The site
  time zone has no test.
- **2026-12-27** Building all of okayfail.com through the preview found
  three cases the subset didn't cover; the subset gained a post for each,
  with its snapshot rebuilt in static mode first. A post's media kept in a
  `files/` folder next to it was caught by the attachments route
  (`/*id/files/:filename`), which now falls back to the document entry at
  the whole path. Front-matter summaries, which templates print raw, go
  through `prefix_root_links`, which rewrites only attribute values so the
  rest of the HTML stays as written. And an export strips the notebook's
  path wherever a URL starts in a feed, not only in `href` and `src` (e.g.
  `<video poster>`).
- **2026-12-27** `bin/start-static server` keeps its pid file inside its
  container, as `build` already did; the checkout's `tmp/pids` belongs to the
  development server.
- **2026-12-28** No subject setting. okayfail.com's posts predate Arquivo
  (Middleman conventions) and keep their titles in front matter, which is
  why static mode kept a given subject; their layout prints it as a linked
  `<h1>`, the permalink. Instead, a site keeps its title as the body's first
  heading, from which the app's rule derives the subject, and a template
  that prints the title itself leaves the heading out of the body with
  `to_html("body", remove_subject: true)`. `remove_subject` stops being a
  notebook setting because it depends on the layout (okayfail.com's post
  layout leaves the heading out, its garden layout keeps it), and
  `Entry#set_subject` keeps the app's rule everywhere. Feeds also leave the
  title heading out, so readers don't show it twice, and removing the
  heading removes the newline after it. okayfail.com and the fixture subset
  moved their titles into their bodies. Checked against okayfail.com:
  `master` built by arquivo's `master`, against the migrated posts built by
  this work, gives the same files, and with `data-sourcepos` stripped
  (line numbers in a migrated post move down two) differs only in the
  feeds' title headings, links wget can't fetch, and the stray `.olderb`
  files.
- **2026-12-28** A notebook imported from a folder syncs like any other:
  `imported_from_folder?` is gone, accepting the risk of accidentally
  editing such a notebook, a transitional problem until notebooks are
  markdown files. Removing it showed that the import itself wrote into the
  site's folder: `EntryImporter` dropped `skip_local_sync` when slicing an
  entry's attributes, and the stylesheet compile and the live reload's
  deletions saved or destroyed entries without it. Each now opts out, and a
  test imports, reloads and pulls a site folder and checks that it's
  untouched. Pushing and pulling skip a notebook without a remote: a pull
  of such a notebook created a git repository in its folder before failing.
- **2026-12-28** Contact pages and feeds go through the contacts
  association, as tag pages go through tags, since a search for `@ana` also
  finds `@anabel`. They exist whatever `disable_mentions` says: that setting
  only tells the renderer not to link mentions.
- **2026-12-28** Smaller changes from review: a link ending in `.htm`
  counts as a page link like `.html`; entry lookup and file serving live in
  `EntriesController`, since the static controller that shared them is gone.
- **2026-12-30** No allowlist of site pages. Each controller rejects its
  writing actions on the preview (entries, notebooks, settings, saved
  searches, direct uploads); other app pages, such as settings and search,
  are served there too. With one trusted user that's enough, and the
  preview host isn't a security boundary: a script in a site's page could
  read those pages on the preview's origin. **Revisit before Arquivo has
  untrusted users**, together with the isolation questions in Discussion.
- **2026-12-30** The timeline lists every visible entry on both hosts,
  ending the stopgap in Discussion; the app's timelines now also show
  calendar events, bookmarks and future-dated entries.
- **2026-12-30** `site_request?` is now `preview_request?`.
- **2026-12-30** Names, to make who does what clear: `LinkRelativizer` is
  now `PipelineFilter::NwoPrefixFilter` (it adds a notebook's nwo prefix to
  root-relative links on every render); `prefix_root_links` is now
  `SiteHelper#add_nwo_prefixes`; and the export's rewriting lives in
  `ExportUrlRewriter#strip_nwo_prefixes`, the one place that strips the
  prefix from what wget leaves alone (absolute URLs, feeds), and the
  place to grow an export inside Arquivo that replaces wget.
