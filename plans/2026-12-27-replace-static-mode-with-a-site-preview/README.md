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
`/filipamv/okayfail/about.html`; the host only decides which controller
answers and which views render. Exporting a site is a crawl of its preview:
`bin/start-static build` imports the site's folder, starts the ordinary
server, and has wget crawl the notebook's preview with a header that marks
the requests as an export. `STATIC_PLS`, `Arquivo.static?` and the second
route table are gone, and CI runs the test suite once.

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
  `/:owner/:notebook/contacts/:name`. In the app these pages show the search
  results for `#name` and `@name`. Search itself keeps its query parameter,
  because sites never link to it.
- Pagination is `/page/:page`, which both route tables already have.

`config/routes.rb` keeps one table. The site's routes come first, under a
constraint that matches the preview host, inside the same
`scope ':owner/:notebook'` as the app's, and without route names. On the
preview host, a request is recognised by the site's route; everywhere, URLs
are generated from the app's named routes, which produce the same paths.
Pages only sites have (`/archive`, `/atom.xml`, `/tags/:name/atom.xml`,
`/hidden_entries`) are drawn only on the preview host; pages only the app has
(editing, settings, creating notebooks) are not drawn there.

With one URL vocabulary, `UrlHelper` loses its branches and only fills in
`owner` and `notebook`; `HashtagFilter`, `MentionFilter`, `WikiLinkFilter` and
`EntryLinker#blacklisted_paths` lose theirs.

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
2. The app's URL shapes: `.html` entry links, tag and contact pages, the
   format fallback. Static mode is unchanged.
3. The preview host, alongside static mode: site routes on the preview host,
   the link filter (off in static mode, which still serves sites at the
   root), `site_root`, the export header, live reload on preview requests,
   the notebook from the path. `bin/test-static-fixture` can build
   from the preview and must produce the committed snapshot.
4. `bin/start-static` switches to the preview, and static mode is deleted:
   the second route table, `Arquivo.static?`, `STATIC_PLS`, the test guards,
   CI's second run, `UrlHelper`'s branches. `.github/copilot-instructions.md`
   is updated.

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

- [ ] On the preview host, a notebook's pages render with its `.site/views`
      and stylesheet; on the app's host the same paths render the app.
- [ ] App-only pages (editing, settings) don't exist on the preview host;
      site-only pages (`/archive`, feeds) don't exist on the app's host.
- [ ] Two notebooks in one data folder each preview their own entries.
- [ ] A root-relative link in an entry renders with the prefix on both hosts;
      protocol-relative and already-prefixed links don't change; `site_root`
      returns the prefix.
- [ ] With the export header, a feed's absolute URLs use
      `.site/config.yaml`'s host and its root-relative links have no prefix;
      without it, they use the preview's host and the prefix.
- [ ] Hashtags, mentions and wiki links point to the same paths in the app
      and the preview; links to entries end in `.html`; the app still serves
      a document entry such as `foo.pdf`.
- [ ] Changing an entry in a notebook with an `import_path` writes no YAML
      and makes no commit.
- [ ] The live reload tests from
      `plans/2026-12-26-add-live-reloading-to-the-static-preview` pass on the
      preview host.
- [ ] Each test fails, at the assertion it is about, when the behaviour it
      names is removed.

Checks:

- [ ] `bin/test-static-fixture`, building from the preview, leaves the
      committed snapshot unchanged, or each change is explained and committed
      with its cause.
- [ ] The crawl's log shows no 404s and no requests outside
      `/<owner>/<notebook>/`, which catches root-relative links nothing
      rewrote, in content, layouts or stylesheets.
- [ ] `git grep -E 'Arquivo\.static\?|STATIC_PLS'` finds nothing, and CI runs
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
