# Quick-start guide and guidelines
## What it is

A note-taking Rails 7.0 app (Ruby 3.2, SQLite). Its promise: notes live as
plain files in git repositories you control. Each **notebook** is a database
row *and* a git repo on disk at `<ARQUIVO_PATH>/notebooks/<name>/`; each
**entry** is a YAML file in that repo (`yyyy/mm/dd/<identifier>/<identifier>.yaml`,
attachments under `files/` with a `file-N.yaml` each). The database is a cache
of the files; the files are the source of truth.

URLs are `/:owner/:notebook/...`; `owner` is `User.name` (hard-coded,
`filipamv`).

## Read these first (in order)

1. `README.md` — what the app does (Filipa is rewriting it; may be stale).
2. `config/routes.rb` — one route table. The same paths on the site preview
   host (`Arquivo.preview_host`, default `preview.arquivo.localhost`) show a
   notebook as its website, read-only; see `ApplicationController#site_request?`
   and `plans/2026-12-27-replace-static-mode-with-a-site-preview/`.
3. `app/models/notebook.rb`, `entry.rb` — the core records. Notebook names are
   both path segments and URL segments (validated `/\A[a-z0-9][a-z0-9_-]*\z/i`).
4. Sync, the heart of the app:
   - `sync_to_disk.rb` — DB → YAML files.
   - `sync_from_disk.rb` — YAML files → DB (`import_from_arquivo_folder`,
     `import_and_sync!`). `override_notebook` is a **test-only** aid.
   - `sync_with_git.rb` — commits, push/pull, and the remote primitives
     (`remote_refs`, `shares_history_with_remote?`, `adopt_remote!`).
   - `git_adapter.rb` — git gem wrapper and the `sync.lock` file lock.
5. Remotes and keys: `git_identity.rb` (per-notebook SSH key, only on disk at
   `.identities/notebook-<id>.key`, generated on create; builds
   `core.sshCommand`), `connect_notebook_with_remote.rb`
   (`ConnectNotebookWithRemote.connect!` — what "Connect & sync" does).
6. `app/controllers/notebooks_controller.rb`, `application_controller.rb`.
7. Jobs: `app/jobs/push_to_git_job.rb`, `pull_all_from_git.rb` (async adapter,
   in-process; both start with `sleep(10)`).

## Running it

Ruby and gems exist only in the Docker image
`ghcr.io/filipamv/arquivo-development:latest` (Colima on macOS). Don't install
Ruby on the host.

- Dev server: `./bin/start-server` (http://localhost:3000, data in
  `tmp/dev-data/`; container name `arquivo-development`). Console:
  `./bin/console`. Shared setup: `bin/helpers/development.sh`.
- Tests, in a throwaway container with a container-local DB:

      docker run --rm --init --pull never \
        --env RAILS_ENV=test --env DATABASE_URL=sqlite3:///tmp/test.sqlite3 \
        --env GIT_AUTHOR_NAME=t --env GIT_AUTHOR_EMAIL=t@example.com \
        --env GIT_COMMITTER_NAME=t --env GIT_COMMITTER_EMAIL=t@example.com \
        --mount type=bind,source="$PWD",target=/arquivo \
        --volume /arquivo/vendor --volume /arquivo/node_modules \
        -w /arquivo ghcr.io/filipamv/arquivo-development:latest \
        bash -c 'bin/rails db:schema:load && bin/rails test'

  Write output to a log under `~/code/session-logs/<date>/<id>/`.
- Sites: `bin/start-static server <folder>` imports a folder of markdown and
  previews it at `http://preview.arquivo.localhost:3001/<owner>/static-input/`
  (it prints the address); `bin/start-static build <folder> [output]` saves
  the site by crawling that preview. `bin/test-static-fixture` rebuilds the
  okayfail.com subset and fails if its committed snapshot changed.
- Colima can't see macOS `/tmp`: anything Docker must mount (worktrees,
  scripts) goes under `~/code/session-scratch`. Pipe one-off scripts via stdin
  instead.

## Testing conventions

- Integration tests preferred (`test/integration/`). Git sync is tested with
  real local bare repos inside `enable_local_sync` (`test/test_helper.rb`);
  without it, `skip_local_sync` keeps tests off the filesystem.
- `with_fake_ssh` + `test/support/fake_ssh` stand in for ssh, so
  `ssh://fakehost/<bare repo>` behaves like a real remote and tests can assert
  which key ssh received.
- Test the site preview with `host! Arquivo.preview_host`; add the
  `X-Arquivo-Export: 1` header to see what a site's export crawls.
- Sample hosts in tests use `example.com`, never real hosts.

## CI and images

- `.github/workflows/continuous_integration.yaml` — on PRs: builds the `test`
  image (x86) and runs the suite in both modes.
- `.github/workflows/publish_container.yaml` + `build_platform_images.yaml` —
  on `master` pushes: native amd64/arm64 builds (no QEMU), push by digest,
  `actions/attest@v4` per digest, merge job verifies attestations, creates
  multi-platform tags, attests the index. `latest` moves only on `master`.
- Dockerfile stages: base → … → install-gems → build → development → test;
  `final` starts from base and copies from build. Gems install with
  `bundle install --local` from `vendor/cache`.

## Traps worth knowing

- `ApplicationController#current_notebook` returns the notebook's *name* on
  its first call in[118;1:3u a request (its last line is a session assignment); it sets
  `@current_notebook` correctly. On `POST /notebooks`, `params[:notebook]` is
  the form's fields, so `create` must skip that before_action.
- `SyncFromDisk#import_from_arquivo_folder` calls `binding.pry` on unparsable
  YAML — it can hang a request in the interactive dev server.
- `.dockerignore` doesn't exclude `vendor/ruby`, so local image builds reuse
  gems installed in your checkout instead of compiling them. CI is unaffected.
- `sassc` (libsass) is end-of-life; it's built with
  `--disable-march-tune-native` to avoid CPU-specific "Illegal instruction"
  crashes from cached layers.
- `GIT_TERMINAL_PROMPT=0` is set app-wide; HTTPS remotes are refused (deploy
  keys are SSH-only).
- Entries refer to their notebook by **name** (string foreign key); renaming
  a notebook would orphan them, so the settings form can't rename.

## Filipa's working preferences (short)

See her Copilot instructions; in this codebase specifically: prefer
`ThingDoer.do_thing` over `.call` (bang if it can raise); comments only for a
non-obvious why, short; small stacked PRs; ask before editing the top-level
README.

Filipa asked for tests text elementals write to go in a folder mirroring
`test/`, `test/extruded/`, "to be able to distinguish parts of the system you
wrote from parts I wrote".

> - In arquivo, tests you write go under `test/extruded/`, mirroring `test/`;
>   don't add tests to files under `test/`.
