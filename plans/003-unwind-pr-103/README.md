# 003: Unwind PR #103
## Motivation

PR #103 (`live-reload-mawl`) was opened in 2024 to add live reloading to
Arquivo's static mode, which builds the website okayfail.com. It grew into
several experiments, some half-finished, and okayfail.com's build has come to
depend on some of them. `cleanup-live-reload` is that branch with `master`
merged in, plus plan 002's snapshot check (`bin/test-static-fixture`), which
builds a subset of okayfail.com and fails if the output changes.

This plan decides each of #103's changes (adopt, rework, or remove), makes
the work on `cleanup-live-reload`, and then merges `cleanup-live-reload` into
`master`. #103 is closed unmerged; its commits stay reachable through that
merge.

## The changes

### Live reloading of entries: remove

With `FFLAG_RELOAD` set, `StaticSite::EntriesController#set_entry` looked for
a file matching the requested path in the import folder on every request and
re-imported it (`EntryImporter#resolve_and_import!`; b5dc0d8a, 23c22574).
Nothing sets the flag. Live reload comes back with previewing: plan 004
adds it to static mode's preview server, and a later plan to previewing a
notebook's site inside Arquivo; either way it stays off when rendering.

Work: remove the `FFLAG_RELOAD` block, `EntryImporter#resolve_and_import!`
and its `looks_like_text?`, and `bin/mawl-server` (unreferenced).
`EntryImporter` itself stays: #103 moved the markdown import into it, and the
static import uses it.

### Live reloading of the stylesheet: keep the convention, remove the reload

#103 (74d1ec39) changed how `stylesheets/application.css.scss` is handled:
it is compiled at import, and its entry is renamed `stylesheets/application.css`
with the compiled CSS as its body, served as `text/css`. On top of that,
`Entry#render_stylesheet!` recompiled it during a request whenever the file's
mtime was newer than the entry, saving the entry during a GET.

Keep the convention, remove the reload (plan 004 brings reloading back for
static mode's preview server).

Work: compile once in `AdHocMarkdownImporter`; the controller serves
`@entry.body`; remove `Entry#render_stylesheet!`, and the never-called
`EntryImporter#render_stylesheet` and `EntryImporter#build_file_path`.
The snapshot didn't change: the first request after an import already
served the CSS compiled at import.

### ERB templates: adopt

Files ending in `.erb` are imported as entries of kind `template`, and
`EntryRenderer#to_html` evaluates their body as ERB, with view and URL helpers,
before rendering markdown (feae41cf, a05b4c1f, 636a56df, 6911fe6c).
okayfail.com's about and garden pages use this to list entries.

Work: remove `Entry.templates`, which filters on `kind: "templates"` while the
kind is `"template"`, so it never matched; nothing calls it.

Known limits, kept:

- Only `to_html` evaluates ERB, not `to_html2`. okayfail.com's views call
  `to_html`; Arquivo's default static views call `to_html2`, where a template
  would show raw ERB. Merging the two methods is separate, later work; they
  also pass options to the markdown pipeline differently (subject removal,
  smart punctuation, sanitizing).
- Templates are trusted code: they run as Ruby in the server, including in
  normal mode and when synced from a notebook's git remote. Accepted while
  Arquivo has one user; revisit before untrusted users.

### `.html` links: adopt as is

- 2831c152 links the archive as `/archive.html` on the hidden entries page.
  It doesn't change the built site (that page is deleted after the crawl, and
  wget saves `/archive` as `archive.html` either way); the static test
  expects it.
- a05b4c1f gives `EntryRenderer::EntryContext` a `default_url_options` of
  `{format: "html"}`. Templates need it: `ActionView::RoutingUrlFor` calls
  `default_url_options`, and without it every template using `link_to`
  raises (measured: about and garden return 500, and 80 snapshot files
  change as links to them break).

No work.

### Import timestamps: adopt as is

0d9f5fe5 gives markdown and ERB entries without `created_at`/`updated_at` in
their front matter their `occurred_at`, instead of the file's ctime/mtime,
which a git checkout doesn't preserve. Measured: with it, touching every
fixture file (as a fresh clone would) leaves the snapshot unchanged; without
it, the Atom feeds' `<updated>` changes. `occurred_at` itself still falls
back to ctime when a file has no date (a TODO in the code).

No work.

### `Entry#source`: fix

`source` records the file an entry was imported from, so that a notebook can
later be written back to the same files. On `master` it is the path relative
to the import folder (e.g. `about.md.erb`); #103's `EntryImporter` (feae41cf)
stores the absolute path inside the container (`/mawl-input/about.md.erb`).

Work: store the relative path again, with a test.

### Static build scripts: fold into `bin/start-static`

`bin/start-static build` runs `bin/mawl-import-and-generate`, which runs
`bin/mawl-import` and then `bin/mawl-generate`; nothing else calls them,
including okayfail.com's scripts.

Work:

- Run `static:import`, `rails server -d` and `static:generate` directly from
  `bin/start-static build`, and remove the three scripts. This drops a
  duplicate `db:prepare` (the entrypoint already runs one; together they cost
  ~3 s of the snapshot check's 54 s), `mawl-generate`'s `-e production`
  (ignored: the container's `RAILS_ENV=development` wins), and its step that
  killed whatever process the checkout's `tmp/pids/server.pid` named. That
  file is shared by every container that mounts the checkout, and container
  PIDs repeat between runs, so it could name an unrelated process; the
  build's server now keeps its pid file inside the container
  (`PIDFILE=/tmp/server.pid`).
- Rename the input mount from `/mawl-input` to `/static-input`, and
  `MAWL_INPUT_PATH`/`MAWL_OUTPUT_PATH` to `STATIC_INPUT_PATH`/`STATIC_OUTPUT_PATH`
  (the output mount stays `/output`). The static notebook takes the mount
  folder's name, so it becomes `static-input`; the snapshot didn't change,
  so the name doesn't reach any page.

Known, unchanged: `rails server -d` can return before the server accepts
connections, so the crawl could start early.

Already done on `cleanup-live-reload`: `bin/start-mawl` replaced by
`bin/start-static`, `bin/start-arquivo` removed, `ARQUIVO_USER` removed.

### Other configuration from #103: adopt as is

- `config/credentials.yml.enc` is deleted (15cdac0e, 38de6b2f). The production
  image must get `secret_key_base` from `SECRET_KEY_BASE`.
- The SQLite production warning is silenced (c452cfac).
- ActiveStorage is served under `/_/…` instead of `/<owner>/_/…`, with a route
  constraint keeping that path away from the owner routes (01f4a341,
  d16750bb); kept when `master` was merged in.

No work.

### Link relativizer: stays removed

7817e463 rewrote root-relative links in normal mode to
`/<owner>/<notebook>/…`; #103 already backed it out (c08bcb98, 8d5d20b8).
A later plan for previewing a notebook's site inside Arquivo, served from
the root of its own host, may make it unnecessary.

## Delivery

One branch off `cleanup-live-reload`, one commit per change above, in this
order, each followed by `bin/test-static-fixture` (any snapshot change is
committed with the change that caused it, and explained):

1. Remove live reloading of entries.
2. Stylesheet: compile at import, remove the reload.
3. Remove `Entry.templates`.
4. Store `Entry#source` as the relative path.
5. Fold the static build scripts into `bin/start-static`; rename the mount
   and variables.

Then both test modes. Filipa reviews the branch locally and merges it into
`cleanup-live-reload`; then `cleanup-live-reload` merges into `master`, #103 is
closed unmerged, and `live-reload-mawl` is deleted.
