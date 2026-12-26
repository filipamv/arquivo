# 004: Live reload for the static preview server

Status: implemented on `filipamv/static-live-reload/reload`, awaiting review.

## Motivation

Arquivo's static mode turns a folder of markdown, ERB pages, stylesheets and
files into a website; okayfail.com is built this way. `bin/start-static
server <input>` serves that site for previewing, from a database imported
from the input folder. Editing, adding or deleting a file in the folder
changes nothing on screen until the folder is imported again, which makes
writing a post slow.

PR #103 had a live reload, removed in plan 003: it re-imported only the file
it guessed a URL meant, by fuzzy-matching file names, so other pages went
stale and new or deleted files were missed, and it only ran with a flag that
nothing set.

## Goal

`bin/start-static server` imports the folder when it starts. After that,
each request first brings the database up to date with the folder,
importing only the files that were added or changed and deleting the
entries of files that were removed. Every page (posts, listings, feeds, the
stylesheet) reflects the folder on the next refresh.

`bin/start-static build` never reloads, so the built site, and the
okayfail.com snapshot (`bin/test-static-fixture`, plan 002), are unaffected.

## Non-goals

Written down if they come up, not fixed here:

- Changes to `.site/config.yaml` take effect on the next server start.
  (`.site/views` is read from the input folder on every request already.)
- A changed file that isn't text (an image replaced under the same name)
  keeps its old bytes; the importer only attaches a file whose name is new.
- Throttling the scan; revisit if it's noticeably slow.
- Previewing a notebook's site inside Arquivo's normal server (a later
  plan), refactoring the importers beyond the two extractions below, and
  merging `EntryRenderer#to_html` and `#to_html2`.

## Design

**Finding changes.** Walk the input folder with the importer's own skip
rules (`.site/`, `.git/`, folders) and record each file's mtime. Measured:
okayfail.com's 529 files take ~18 ms (64 ms cold) through Colima's file
sharing. Compare with a map of path → mtime saved after the previous import,
as a JSON file in the data folder, next to the database. Keeping it on disk
means it survives server restarts and development-mode code reloading. With
no map yet, import the whole folder.

(The map is a small version of git's index. Git itself was set aside here:
the input folder is mounted without its repository's `.git`, and git refuses
repositories owned by another uid, which is the case inside the container.
Detecting changes with git suits the later in-app preview, where Arquivo
manages the notebook's repository.)

**Applying them.**

- New path, or a different mtime: import that file, exactly as the folder
  import does. This needs the import of one file pulled out of
  `AdHocMarkdownImporter#process_import_path`'s loop into a method both use.
- Path in the map but gone from disk: destroy the entry whose `source` is
  that path. (`Entry#source` holds the path within the input folder since
  plan 003.)
- Anything under `stylesheets/` changed or removed: recompile
  `stylesheets/application.css`. This needs the compile pulled out of
  `AdHocMarkdownImporter#process_templates` into a method both use.
- Save the new map.

**Concurrency.** Puma serves requests on several threads. The map file is
held with an exclusive `flock` while comparing and importing, so two
requests don't import the same change twice.

**Where it runs.**

- `StaticSiteReloader` (new) does the above for one input folder.
- `rake static:refresh` (new) runs it once; `bin/start-static server` runs it
  before starting the server, so the server starts from an up-to-date
  database.
- A `before_action` in `StaticSite::StaticSiteController` runs it before
  every static-site request when `STATIC_RELOAD` is set; `bin/start-static
  server` sets it, `build` and `console` don't.

**Mtime caveat.** A `git checkout` or pull rewrites mtimes, so the next
request re-imports everything it touched: correct, just slow once.

## Tests

In `test/extruded/integration/static_site_import_export_test.rb` (tests
written by Copilot live under `test/extruded/`), static mode, on a
copy of a fixture in a temporary folder (never the committed fixture),
refreshed once, with `STATIC_RELOAD` set:

1. Edit a post's file: its page shows the new text.
2. Add a post file: its page exists.
3. Delete a post file: its page is gone (404).
4. Edit a stylesheet partial (`simple_site_with_stylesheets`):
   `/stylesheets/application.css` changes.
5. Without `STATIC_RELOAD`, an edit doesn't show.

Each must fail with the reload removed, at the assertion it's about. Then
`bin/test-static-fixture` (unchanged; it also guards the two extractions)
and both test modes.

## Manual check

On okayfail.com, with arquivo on this branch: `script/server.sh`; edit a
post and refresh; add a post and open it; delete it; edit the garden index
(`.erb`), a layout in `.site/views`, and the stylesheet.

## Results (2026-12-26)

- Tests: the five above pass; with the reload disabled, the four reload
  tests fail (edit at its `<h1>` assertion, delete at `assert_raises`,
  stylesheet at `assert_includes`, add at the page lookup itself).
  `bin/test-static-fixture` unchanged; both test modes pass.
- Manual, on okayfail.com with a fresh data folder: the server answered 19 s
  after starting (full import included); an edited post showed on the next
  request (86 ms), an unchanged request took 40 ms, a new post appeared and
  the garden index listed it, a deleted post returned 404, and edits to a
  stylesheet partial and to a `.site/views` layout showed on the next
  request.
- Found on the way: a data folder imported before plan 003 renamed the input
  mount still holds a notebook named `mawl-input`. Static mode serves
  `Notebook.first`, so every page then renders without the site's templates
  (500). Building once (`script/build.sh` empties the data folder) fixes it.

## Delivery

One branch off `master`: this plan; the two extractions (snapshot
unchanged); the reloader, rake task, switch and `before_action`; tests.
Reviewed locally before merging.
