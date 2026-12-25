# 002: A snapshot test built from okayfail.com

Status: draft.

## Motivation

Arquivo's static mode (`STATIC_PLS=1`) turns a folder of markdown, ERB pages,
stylesheets and files into a website. Its only consumer is Filipa's site,
okayfail.com, built by `script/build.sh` in the okayfail.com repository,
which runs Arquivo's `bin/start-static build`: import the folder into a fresh
notebook, start the server, crawl it with wget, and write the crawl to an
output folder.

We're about to change much of that pipeline while adding features, and
okayfail.com must keep rendering at every step. Nothing checks that today.
The static tests (`test/integration/static_site_import_export_test.rb`) use
small hand-made sites under `test/fixtures/static_sites/`, never run wget,
and don't use okayfail.com's templates or the features it relies on. Three of
them also fail on the branch where okayfail.com's features live today
(`cleanup-live-reload`, which carries PR #103's static-mode work with
`master` merged in): lines 100, 214 and 262, because they still encode the
behaviour #103 changed.

## Goal

A copy of a representative subset of okayfail.com's source, and the output
Arquivo builds from it, both committed. The check rebuilds the output the
same way okayfail.com's `script/build.sh` does and requires it to be
unchanged: the same set of files, byte for byte.

The committed output is a snapshot. A PR that changes the output on purpose
rebuilds it, and the snapshot's diff is reviewed with the PR: it shows exactly
what the change does to the real site.

## Non-goals

- Covering all of okayfail.com; the subset is chosen for coverage per second
  of build time.
- Replacing wget.

## The subset

Copied from okayfail.com's `source/` into
`test/fixtures/static_sites/okayfail_subset/` (publishing `.site/` is fine;
the repository used to be public):

- `.site/config.yaml` and `.site/views/`: the site's layout, header, entry and
  garden templates (Rails view overrides). `.site/script/` generated the
  azulejo pages and isn't needed to render them.
- `stylesheets/`: the SCSS manifest and everything it imports (bourbon, neat,
  bitters, normalize).
- `2018/rent-control-great-security-of-tenure.html.markdown`: the long
  essay. It links files whose names contain spaces
  (e.g. `img/Canada Housing Starts 1951-2001.xlsx`), which exercises URL
  encoding.
- `2017/saints-of-little-portugal.html` and
  `2017/saints-of-little-portugal/` (67 pre-generated HTML pages): the
  azulejos essay.
- `garden.md.erb`, `garden/index.md.erb`, and the newest garden post,
  `garden/everyone-transitions.md` (`occurred_at: 2025-01-03`).
- Every file those pages reference from `img/` and `assets/`, copied as-is
  (the spreadsheets and PDFs are 68–504 KB). Get the exact list by building
  the subset once and keeping what wget fetched. A missing file changes the
  output: wget's `--convert-links` rewrites links to files it couldn't fetch
  as absolute `http://localhost:3000/…` URLs.
- Images in `img/azulejos/` (70 files, 130 MB) and `img/azulejos/thumb/`
  (68 files): every one is a copy of
  `img/azulejos/thumb/azulejo-dovercourt-IMG_9103.jpg` (73 KB) under its own
  name. Git stores identical files once, but each checkout and each build
  writes every copy, so the thumbnail keeps that to ~10 MB instead of
  ~168 MB with the 2.4 MB original.
- `2017/saints-of-little-portugal/` is copied as it is, including
  `show.html.olderb`, an old template that the real build publishes as a
  page with unrendered ERB in it. The snapshot should mirror production,
  faults included.

## Rebuilding and checking

One script, `bin/check-static-fixture` (name to taste), builds and compares.
It mirrors okayfail.com's `script/build.sh`:

1. Empty its data folder (e.g. `tmp/static-fixture-data`) and the snapshot
   folder, `test/fixtures/static_output/okayfail_subset/`.
2. `DATA_FOLDER=… bin/start-static build test/fixtures/static_sites/okayfail_subset test/fixtures/static_output/okayfail_subset`
3. Compare the snapshot folder with the last commit (tracked changes and new
   files), print the changed files and a diff stat, and exit 1 if anything
   changed, 0 if not.

Updating the snapshot is the same command: run it, review the diff, commit.
Because the comparison is against the last commit, a rebuilt snapshot that's
staged but not yet committed still reports as changed; in CI, with a fresh
checkout, that can't happen.

The build and the check share one code path, which is also okayfail.com's. A
check inside the Rails suite would render in the test environment, on a
different port, without Docker; any difference between those and the real
build would fail the snapshot for reasons unrelated to the change (a risk,
not observed).

For CI to run it:

- `bin/helpers/development.sh` always passes `--tty`, which fails without a
  terminal; pass it only when stdin is a terminal.
- It requires a git name and email in the checkout's config; CI sets them.
- It uses the published development image unless `ARQUIVO_DEV_IMAGE` names
  another; CI should build the image from the PR's Dockerfile, as the test job
  does today.

## Acceptance

- Fidelity: each essay page in the snapshot is byte-identical to the same
  page in okayfail.com's committed `output/`. (Pages that list posts, such as
  the garden index, archive and tags, differ because the subset has fewer
  posts.) The only `localhost:3000` links in the snapshot are ones the real
  output also has.
- Two builds in a row produce no diff (the only cache key,
  `application.css?cache=…`, is bumped by hand in the templates).
- Breaking a feature shows up in the check: e.g. revert the `.html` archive
  link (2831c152) and the archive pages differ.
- The three failing static tests are updated or retired where the snapshot
  supersedes them, so CI on `cleanup-live-reload` is green.
- Build time is noted in the PR (the SCSS compile is the likely cost).

## Note for later: the snapshot encodes wget's choices

The snapshot includes artefacts of how wget names files: `.html` appended by
`--html-extension`, and query strings kept in file names, e.g.
`stylesheets/application.css?cache=20260811.css`. That's correct while wget
is the exporter. If an in-process exporter replaces it, decide which of these
are the site's real URLs and which were wget's, rather than making the new
exporter imitate wget.

## Delivery

One PR into `cleanup-live-reload`: the subset, the snapshot,
`bin/check-static-fixture`, CI running it, and the three old tests updated or retired.
