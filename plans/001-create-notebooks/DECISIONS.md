# 001: Decisions

Decisions made after the plan in [README.md](README.md) was written. The
plan's own "Decisions" section covers the ones made up front.

## Remotes must be SSH addresses, and git never prompts (December 2026)

**What happened.** A notebook was connected to an `https://` remote. git
asked for a username and password on the development server's terminal, and
the request hung until the git process was killed by hand.

**Decision.**

- A notebook's remote must be an SSH address (`git@github.com:you/notes.git`
  or `ssh://...`) or a local path. `Notebook` refuses `http://` and `https://`
  remotes with a message that asks for the SSH address.
- The check only runs when the remote changes. A notebook saved with an HTTPS
  remote before this check can still be saved; "Connect & sync" refuses it
  without running git and asks for the SSH address.
- `GIT_TERMINAL_PROMPT=0` is set for the whole app (`config/application.rb`).
  Any git command that would prompt for credentials fails at once with
  "terminal prompts disabled", including the background push and pull jobs
  for notebooks that still have an HTTPS remote.
- The settings form now shows validation errors as an alert; before, a failed
  save redirected without saying anything.

**Why not support HTTPS.** Arquivo authenticates with a per-notebook SSH key
registered as a GitHub deploy key, and deploy keys only work over SSH.
Signing in over HTTPS needs a token (a personal access token or a GitHub App
installation token), which is a separate authentication scheme with its own
storage, scoping, and renewal. Rewriting GitHub HTTPS addresses to SSH ones
automatically was considered and rejected: the settings page would no longer
show the remote that is actually configured.

## Private keys live only on disk, and Arquivo generates them (December 2026)

**What changed.** The plan kept each notebook's private key in the
`notebooks` table, and let people paste their own key into a write-only
field on the settings page.

**Decision.**

- A notebook's private key lives only on disk, at
  `<arquivo_path>/.identities/notebook-<id>.key`, with its public key next to
  it in `notebook-<id>.key.pub`. The path uses only the notebook's id. The
  `notebooks.private_key` column is dropped; before dropping it, the
  migration writes any stored key that isn't on disk yet.
- Arquivo generates the key (Ed25519, no passphrase) when a notebook is
  created, and points the repository's `core.sshCommand` at it. Notebooks
  created before that have a "Generate key" button on their settings page;
  "Replace with a new key" replaces an existing key, after a confirmation.
- Generating always overwrites both files. A key left on disk by an earlier
  database belonged to another notebook with the same id, and may be
  registered on that notebook's remote.
- There are no user-supplied keys. The settings form accepts only the
  remote, which also stops it renaming notebooks.

**Why.** The key exists in one place, a file whose permissions ssh enforces,
instead of also in database rows and anything copied from them. And no private
key has to be sent through a web form.

**Supersedes** what [README.md](README.md) says about storing and pasting
private keys: the non-goal of keeping keys in the table; the "Keys" section's
paste-your-own fallback; tests c and d, which set and store `private_key`, and
test e ("Blank keeps the key"); `GitIdentity.generate_private_key` and
`#write!`; `update` dropping a blank `private_key`; and the settings page's
"Use my own key" section.

## The create form turns names into valid notebook names (December 2026)

`NotebooksController#create` runs the submitted name through `parameterize`,
so "My Notes!" becomes `my-notes` and "../evil" becomes `evil`. Names that are
still invalid (such as `_`, or `!!!`, which becomes blank) or already taken
are refused as before.

This happens in the controller, not in `Notebook`. Importers create notebooks
from names on disk, and entries refer to their notebook by name, so an
importer must refuse a name it can't use rather than silently rename the
notebook.

## A notebook has the same name on every install (December 2026)

Pulling and adopting import entries as their files describe them, including
the name of the notebook they belong to. That assumes the notebook is called
the same thing on every install that shares its remote, which is how
notebooks are used in practice. Importing isn't adversarial, so Arquivo
doesn't defend against a remote written under another name.

`SyncFromDisk`'s `override_notebook` flag, which files every imported entry
under the importing notebook regardless of its file, stays a testing aid:
tests that simulate two installs in one database need two notebook names.
