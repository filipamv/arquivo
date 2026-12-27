# Add Live Reloading to the Static Preview
**Date:** 2026-12-26 **Author:** [claude-opus-5.5#a011]

## Outcome

While `bin/start-static server` previews a site, an edit to a file in the
site's folder shows on the next page refresh. Before each request, the
server imports the files that were added or changed since the last request,
removes the entries of files that were deleted, and recompiles the
stylesheet if anything under `stylesheets/` changed, so every page (posts,
listings, feeds, the stylesheet) matches the folder. Building the site
(`bin/start-static build`) never reloads.

## Motivation

Filipa writes okayfail.com, her website, as a folder of markdown, ERB pages
and stylesheets, edited in a code editor and built by Arquivo's static mode.
Previewing a post meant importing the whole folder again after every edit,
which makes writing slow. She wants to edit a file and see the result on
refresh, the way static site generators' preview servers work.

Arquivo once had a live reload, added and later removed with PR #103 (see
`plans/003-unwind-pr-103`). It re-imported only the file it guessed the
requested URL meant, by fuzzy-matching file names, so other pages went stale
and new or deleted files were missed; and it only ran behind a flag nothing
set. Since plan 003, every imported entry records its file in `Entry#source`
(its path within the folder, extension included), so a file can be matched
to its entry exactly, which this change relies on.

This is a deliberately small step, needed soon for writing posts. The
longer-term goal is previewing a notebook's site inside Arquivo's normal
server.

## Design

- **`AdHocMarkdownImporter`**: the folder import's loop body becomes
  `import_file!(notebook, file_path)`, and the stylesheet compile becomes
  `compile_stylesheet(notebook)`, so the folder import and the reload share
  them.
- **`StaticSiteReloader`** (new), for one input folder:
  - Walks the folder with the importer's skip rules (`.site/`, `.git/`,
    folders) and records each file's mtime.
  - Compares with the path → mtime map saved by the previous refresh, a JSON
    file in the data folder (`static-reload/<folder name>.json`), so it
    survives server restarts and development-mode code reloading. With no
    map, it imports the whole folder.
  - Imports new or changed files with `import_file!`; destroys the entry
    whose `source` is a deleted path; recompiles the stylesheet if any path
    under `stylesheets/` changed or was deleted; saves the new map.
  - Holds an exclusive `flock` on the map file throughout, because the
    server handles requests on several threads.
- **`rake static:refresh`** (new) runs one refresh. `bin/start-static server`
  runs it before starting the server, then serves with `STATIC_RELOAD=1`.
- **`StaticSite::StaticSiteController#live_reload_notebook`**: a
  `before_action`, active only when `STATIC_RELOAD` is set, that refreshes
  the current notebook's input folder before every static-site request.

## Non-goals

- Changes to `.site/config.yaml` take effect at the next server start.
  (`.site/views` is read from the folder on every request already.)
- A file that isn't text, replaced under the same name (an image), keeps its
  old bytes: the importer only attaches files whose names are new.
- Throttling the scan.
- Previewing inside Arquivo's normal server, refactoring the importers beyond
  the two extractions above, and merging `EntryRenderer#to_html` and
  `#to_html2`.

## Verification

Tests in `test/extruded/integration/static_site_import_export_test.rb`
(tests written by Copilot live under `test/extruded/`), static mode, on a
copy of a fixture in a temporary folder:

- [x] An edited post shows on the next request.
- [x] An added post's page exists.
- [x] A deleted post's page is gone (the test environment raises
      `RecordNotFound` where a browser gets a 404).
- [x] An edited stylesheet partial changes `/stylesheets/application.css`.
- [x] Control: with reloading off, an edit doesn't show.
- [x] With the reload disabled, the four reload tests fail at the assertions
      they're about, and the control passes.
- [x] `bin/test-static-fixture` (plan 002) is unchanged, so the build and the
      two extractions behave as before; both test modes pass.

By hand, on okayfail.com with `bin/start-static server` and a fresh data
folder:

- [x] The server answers 19 s after starting, full import included.
- [x] An edited post shows on the next request (86 ms); an unchanged request
      takes 40 ms.
- [x] A new post appears, and the garden index lists it; a deleted post
      returns 404.
- [x] Edits to a stylesheet partial and to a `.site/views` layout show on
      the next request.

## Discussion

- **Whole folder, not the requested page.** Re-checking only the requested
  page's file is cheaper and enough for editing one post, but leaves
  listings and feeds stale and misses new and deleted files. Scanning the
  folder costs ~18 ms per request for okayfail.com's 529 files (64 ms cold),
  measured through Colima's file sharing. Chose the whole folder.
- **An mtime map, not git.** The map is a small version of git's index.
  Git was set aside here: the input folder is mounted without its
  repository's `.git`, and git refuses repositories owned by another uid,
  which is the case inside the container. Detecting changes with git (what
  changed since the last imported commit, plus what's uncommitted) suits
  previewing inside Arquivo, where it manages the notebook's repository, and
  matches how Arquivo's pull already imports only what a pull changed.
- **No map file?** A stamp file (re-import files newer than the stamp, as
  `make` does, with deletions found through `Entry#source`) would avoid the
  map, but the stamp gets the VM's clock while edits get the host's, and
  drift can hide an edit. An in-memory map with a full import at every
  server start (19 s for all of okayfail.com) avoids files entirely. Kept
  the map file: no clock dependence, and fast restarts.
- **Open: which notebook static mode serves.** Static mode serves
  `Notebook.first`, so a second notebook in a data folder silently takes
  over (see Decisions). Worth replacing.

## Decisions

- **2026-12-26** `bin/start-static server` imports the folder at startup
  (`rake static:refresh`), rather than serving whatever the last build left;
  the first time takes 19 s for okayfail.com, later starts are incremental.
- **2026-12-26** The `before_action` is named `live_reload_notebook`.
- **2026-12-26** The tests live in `test/extruded/`, not in the existing
  `test/integration/static_site_import_export_test.rb`.
- **2026-12-26** Follow-up found while checking by hand: a data folder
  imported before plan 003 renamed the input mount holds a notebook named
  `mawl-input`, which `Notebook.first` then serves, so every page renders
  without the site's templates (500). Building once (`script/build.sh`
  empties the data folder) fixes it.
