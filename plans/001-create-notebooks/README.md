# 001: Create notebooks and connect them to a git remote from the UI

Decisions made after this plan was written are in [DECISIONS.md](DECISIONS.md);
known problems and improvements not yet scheduled are in
[FOLLOWUPS.md](FOLLOWUPS.md).

## Motivation

Arquivo's promise is that your notes live in plain files, in a git repository
you control, and that they outlive the app. Today, honouring that promise takes
a Rails console:

- A fresh install has no notebooks. The root page redirects to
  `/notebooks/new`, which says "you'll have to create something through the
  console first".
- A notebook's remote and SSH key can be set on its settings page, but nothing
  verifies them. Push and pull failures are caught and written to the debug
  log, so a misconfigured remote fails silently and forever.
- Restoring a notebook from an existing remote, for example on a new machine,
  has no working code path. `Notebook.create_from_remote` calls Ruby's
  `Object#clone` instead of `SyncWithGit#clone!`, and `clone!` passes its
  arguments to the `git` gem (1.7.0) in a shape it doesn't accept. Both fail
  on their first call.

## Goals

1. Create a notebook from the browser, including on a fresh install.
2. Give each notebook an SSH key without pasting a private key into a web form:
   Arquivo generates the key and shows only the public half, to be registered
   as a GitHub deploy key.
3. Connect a notebook to a remote with one button that is always safe to press:
   it pushes to an empty remote, adopts a remote's history into a fresh
   notebook, syncs when both share history, and refuses (changing nothing)
   when they don't.
4. Report what happened, including git's own error text when it fails.
5. Stop leaking secrets: never render a stored private key back into HTML,
   and stop disabling SSH host-key checking.

## Non-goals

- Moving keys out of the `notebooks` table. The private key stays in its
  current column. *Superseded in review: private keys now live only on disk,
  and the column is dropped; see [DECISIONS.md](DECISIONS.md).*
- Surfacing failures from the background push and pull jobs. Connecting
  reports its own errors synchronously; background failures remain log-only.
- Merging unrelated histories (a notebook with its own entries connected to a
  remote that already has different history).
- Renaming or deleting notebooks.

## How it works today

A notebook is a database row (`name`, `colour`, `remote`, `private_key`,
`import_path`). Its name is both a URL segment (`/:owner/:notebook/...`) and a
folder name (`<ARQUIVO_PATH>/notebooks/<name>`).

- `Notebook` `after_create :initialize_git` writes `notebook.yaml`, initialises
  a git repository with Arquivo's `.gitattributes` and its `newest-wins` merge
  driver, and commits.
- Saving an entry commits it (`SyncWithGit#sync_entry!`) and enqueues
  `PushToGitJob`, which pushes the current branch to `origin`.
- At most every 15 minutes, any request enqueues `PullAllFromGit`. It pulls
  every notebook, then imports changed YAML files into the database through
  `SyncFromDisk`.
- Saving a remote or key on the settings page calls
  `SyncWithGit#setup_git_remote_and_key!`. That method sets `origin`, writes
  the key to `<ARQUIVO_PATH>/.identities/notebook-<id>.key`, and sets
  `core.sshCommand` to `ssh -o StrictHostKeyChecking=no -i <key>`. It does
  nothing at all when no remote is set.

Known defects this plan fixes along the way:

- The settings form renders the stored private key into the page:
  `form.text_area :private_key` emits the key inside the `<textarea>`.
- `Notebook` has no validations. Names such as `../x`, `a/b`, `has.dot`, `_`,
  or duplicates break routing or escape the notebooks folder.
- The colour form crashes without saving. `NotebooksController#update` skips
  the `current_notebook` before_action, and the first call to
  `current_notebook` in a request returns the notebook's name, not the
  notebook. `update` also looks the notebook up by `params[:id]`, but the
  colour form posts to `update_notebook_path`, which carries it as
  `params[:notebook]`, and sends no notebook attributes.
- `git init` in the development image (git 2.39) creates `master`. A remote
  whose default branch is `main` can't be pulled into it.

## Design

### Attach a remote; never clone

Every notebook already has a local repository from the moment it is created,
so connecting a remote never needs a clone. Instead:

1. Set `origin` and the notebook's SSH command on the existing local repo.
2. Ask the remote what it has (`ls-remote`).
3. Decide:

| Remote          | Local                          | Action                                                         | Outcome        |
| --------------- | ------------------------------ | -------------------------------------------------------------- | -------------- |
| unreachable     | any                            | nothing                                                        | `:unreachable` |
| empty           | any                            | push the current branch                                        | `:pushed`      |
| has history     | no entries (fresh)             | fetch, replace local branch with the remote's, import entries  | `:adopted`     |
| has history     | shares history with remote     | pull, then push                                                | `:synced`      |
| has history     | has entries, unrelated history | nothing                                                        | `:diverged`    |

Why not clone: a clone needs a notebook record without a repository behind
it, which the rest of the app (entry saves, the periodic pull) does not
expect. Attaching keeps "restore from a remote" and "start fresh" on one code
path. The local branch also takes the remote's default branch name, which
removes the master/main mismatch. Finally, the `git` gem's `ls_remote` and
`fetch` run inside a repository, so the notebook's `core.sshCommand` applies
without shelling out.

`Notebook.create_from_remote` and `SyncWithGit#clone!` are deleted.

### Keys

Arquivo generates an Ed25519 keypair per notebook (`ssh-keygen`, available
in the image) and shows the public key with instructions to add it as a
deploy key with write access. GitHub deploy keys are scoped to one
repository, which matches one key per notebook. Pasting your own private key
remains possible as a fallback, but the field is write-only: it is always
rendered empty, a blank submission keeps the existing key, and the page shows
the key's fingerprint instead.

Host keys are verified trust-on-first-use (`StrictHostKeyChecking=accept-new`)
against a known-hosts file in `.identities/`. The first connection to a host
records its key; a later mismatch is refused.

### Decisions

- Connect runs synchronously inside the request. It takes seconds, and its
  errors go straight back to the person who pressed the button.
- When a fresh notebook adopts a remote whose `notebook.yaml` has a different
  name or colour, the local notebook's values win and the file is rewritten
  on the next sync. *Accepted with some hesitation; worth revisiting once the
  flow is in use.* *As built, entry saves don't rewrite `notebook.yaml`; only
  re-initialising the repository (saving a changed remote or key) or a full
  export does, so the remote's file can stay as it was for a long time.
  Entries are unaffected: adopting and pulling both file every entry under
  the local notebook, whatever name its file records.*
- `SyncWithGit#push!` and `#pull!` raise on failure instead of swallowing
  errors. `PushToGitJob` and `PullAllFromGit` catch and log, keeping their
  current behaviour. Connect needs the errors to report them.

## Tests first

Tests are integration tests where possible, following the existing git-sync
tests in `test/models/local_syncer_test.rb`. Remotes are real local bare
repositories inside `enable_local_sync`. Every test below should fail before
its implementation exists, for the reason it names.

`test/integration/notebook_setup_test.rb`:

- **a. Fresh install.** `GET /` leads to a form. Posting `name: "work"`
  creates the notebook and its repository and redirects to its settings page.
- **b. Bad names.** `../evil`, `a/b`, `has.dot`, `_`, blank, and a duplicate
  name each get a 422, create no record, and write nothing under the data
  folder.
- **c. The key is never echoed.** A notebook whose `private_key` contains
  `SECRET-MARKER` renders a settings page that doesn't contain the marker, and
  that does show the key's fingerprint.
- **d. Key generation.** Pressing "Generate key" stores an Ed25519 private key,
  and the settings page shows the matching `ssh-ed25519 ...` public key.
- **e. Blank keeps the key.** Submitting the settings form with an empty key
  field leaves the stored key unchanged.

`test/integration/notebook_remote_test.rb`:

- **f. Empty remote.** Connecting pushes; the bare repo contains the notebook's
  first commit.
- **g. Remote with history.** A remote seeded on `main` by a second syncer, with
  entries. Connecting a fresh notebook adopts it: the entries appear in the
  database, local HEAD equals the remote's, and the local branch is `main`.
- **h. Unrelated histories.** A notebook with its own entries, connected to an
  unrelated remote, is refused. Its git log and entries are unchanged, and the
  page shows an alert.
- **i. Already connected.** Connecting again pulls the remote's new entries,
  then pushes local ones.
- **j. Unreachable remote.** The alert contains git's own error text.
- **k. The key reaches ssh.** A test-only setting replaces the `ssh` binary with
  `test/support/fake_ssh`. The script logs its arguments, then runs git's
  requested command locally, so a remote of `ssh://fakehost/<bare repo path>`
  behaves like a real one. The test asserts that `ls-remote`, `fetch`, `push`
  and `pull` all ran with `-i <the notebook's key>` and
  `StrictHostKeyChecking=accept-new`. Without the fake, a test could only
  compare configuration strings, which restates the implementation.

## Components

### `Notebook` (existing)

- Validates `name`: present, unique ignoring case, and matching
  `/\A[a-z0-9][a-z0-9_-]*\z/i`. The name is a path segment and a URL segment,
  so anything else is unsafe. Uniqueness ignores case because on a
  case-insensitive filesystem `Work` and `work` would share one folder.
- `#identity` returns the notebook's `GitIdentity`.
- `create_from_remote` is deleted.

### `GitIdentity` (new, `app/models/git_identity.rb`)

Owns a notebook's SSH key on disk and the SSH command that uses it. Split out
of `SyncWithGit` because ls-remote, fetch, push and pull all need the same
command, and key handling is its own concern.

- `.generate_private_key(comment)` runs `ssh-keygen -t ed25519 -N ""` in a
  temporary directory and returns the private key.
- `#key_path` is `.identities/notebook-<id>.key`; `#known_hosts_path` is
  `.identities/known_hosts`.
- `#write!` writes the key with mode `0600` (moved from `SyncWithGit`).
- `#public_key` and `#fingerprint` use `ssh-keygen -y` and `ssh-keygen -l`.
- `#ssh_command` returns
  `<ssh> -i <key> -o IdentitiesOnly=yes -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile=<known_hosts>`,
  with paths shell-escaped. `<ssh>` comes from configuration so tests can
  substitute the fake. *As built, it also passes `-o BatchMode=yes -o
  ConnectTimeout=10`, so that a passphrase prompt or an unresponsive host
  fails instead of hanging the request.*

### `SyncWithGit` (existing; git primitives)

- `#setup_git_remote_and_key!` writes the key and sets `core.sshCommand` even
  when no remote is set, so a key can be generated before a remote exists.
- `#remote_refs` wraps `ls_remote("origin")`. The remote's default branch is
  the branch whose SHA matches its `HEAD`. *As built, it runs `git ls-remote
  --symref origin`, which names the branch `HEAD` points at; matching
  commits can't tell apart two branches at the same commit, so it is only
  the fallback.*
- `#shares_history_with_remote?(branch)` checks `merge-base`.
- `#adopt_remote!(branch)`, under the sync lock: fetch, `checkout -B <branch>
  origin/<branch>`, reapply the merge-driver config, and import everything
  through `SyncFromDisk`.
- `#push!` and `#pull!` raise on failure.
- `#clone!` is deleted.

*As built, the new primitives run the git CLI in the notebook's repository
rather than through the `git` gem (1.7.0): the gem's `ls_remote` runs outside
any repository, so `core.sshCommand` wouldn't apply, and its errors mix the
command line into git's output. `#pull!` also now files every pulled entry
under the pulling notebook (`override_notebook` defaults to true); otherwise
pulling an edit made on an install that calls the notebook something else
moves the entry out of this notebook.*

### `ConnectToRemote` (new, `app/models/connect_to_remote.rb`)

Decides what connecting means, given the state of both sides (see the table
above). `#call` returns a result with an `outcome` and a human-readable
`message`. *As built, two outcomes join the table's five: `:no_remote` when
the notebook has no remote, and `:failed` when git fails after the remote
was reached, for example a deploy key without write access.*

### `NotebooksController` and routes

- `new` renders the create form. On a fresh install it keeps the "Hey,
  stranger" welcome around the form.
- `create` creates the notebook and redirects to its settings page, or
  re-renders the form with a 422.
- `update` finds the notebook by `params[:id] || params[:notebook]`, which fixes
  the colour form, and drops a blank `private_key` from the params.
- `generate_key` stores a fresh key, applies it, and redirects to settings.
- `connect` runs `ConnectToRemote`, puts its message in the flash, and
  redirects to settings.
- New routes inside the notebook scope: `post "/settings/generate_key"` and
  `post "/settings/connect"`.

### Views

- `notebooks/new`: the name form.
- The settings page's git section:
  - the remote field;
  - the fingerprint and public key, with deploy-key instructions;
  - a "Generate key" button;
  - a collapsed "Use my own key" section with an always-empty textarea;
  - a "Connect & sync" button.
- The application layout renders flash messages. It doesn't today.
- The sidebar's notebook switcher gets a "New notebook" link.

## The whole flow

1. A fresh install's root redirects to the create form. Creating a notebook
   initialises its local repo and lands on its settings page.
2. "Generate key" writes the key and configures git to use it. The page shows
   the public key, which you add to the GitHub repository as a deploy key.
3. Saving the remote sets `origin`.
4. "Connect & sync" runs `ConnectToRemote` and reports the outcome.
5. From then on, the existing push-on-save and periodic pull keep it in sync.

## Delivery

A stack of small branches, each building and passing on its own:

1. `filipamv/notebook-setup/plan`: this document.
2. `filipamv/notebook-setup/name-validation`: `Notebook` validations, tested
   at the model level in `test/models/notebook_test.rb` (the create route
   doesn't exist yet).
3. `filipamv/notebook-setup/git-identity`: `GitIdentity`, `accept-new`
   host-key checking, the write-only key field, flash messages in the layout,
   the `update` lookup fix, the fake-ssh harness. Tests c, e, and k for push
   and pull.
4. `filipamv/notebook-setup/create-ui`: `new` and `create`, the welcome page,
   the sidebar link. Tests a and b.
5. `filipamv/notebook-setup/connect`: key generation, `ConnectToRemote`, the
   new `SyncWithGit` primitives, the clone-code deletion. Tests d, f-j, and
   the rest of k.

Every branch runs the full suite in both normal mode and static mode
(`STATIC_PLS=1`). Routes that only exist in normal mode are skipped in static
mode, as existing tests do with `if Arquivo.static?`.

## To check before relying on

- Git probes a custom SSH program with `-G` to detect whether it is OpenSSH.
  The fake must handle that probe, or the test must pin `ssh.variant`.
  *Confirmed with git 2.39.5 in the development image; `fake_ssh` answers
  the probe.*
- Which `SyncFromDisk` entry point performs a full import for adopt. It must
  not fall back to importing arbitrary Markdown when `notebook.yaml` is
  missing; adopt should refuse instead. *Resolved: adopt checks for
  `origin/<branch>:notebook.yaml` before touching the local branch, then
  calls `import_from_arquivo_folder` (which has no Markdown fallback,
  unlike `import!`) with the local notebook passed in, so no second notebook
  is created, and entries are imported without per-entry commits or pushes.*
- `ssh-keygen -y` refuses key files that aren't mode `0600`. *Confirmed
  (OpenSSH 9.2); `GitIdentity` writes keys, including temporary copies,
  with mode `0600`.*
