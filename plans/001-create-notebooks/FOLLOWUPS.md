# 001: Follow-ups

Work found while building and using the create-and-connect flow, not yet
scheduled. Each item says what goes wrong, why it matters, and the direction
we'd take.

## Connecting and syncing

### Run "Connect & sync" in a background job and record each sync's outcome

Connecting runs inside the web request. Adopting a remote with history
imports every entry and attachment, which takes minutes for a large notebook
and holds the request open the whole time.

Moving it to a job means its outcome can no longer go in a flash message, so
the job needs to record it: when the last sync ran, its outcome, and git's
message. The settings page shows that record. The background push and pull
jobs (`PushToGitJob`, `PullAllFromGit`) should write the same record: today
their failures only reach the log, so a broken remote fails silently.

Jobs currently run on the in-process async adapter, so a job is lost if the
server restarts, and both jobs start with a `sleep(10)` workaround. A job that
can stop halfway makes it more important that a partial adopt can be resumed.

### Run every git command that talks to a remote through one helper that reports crashes

`SyncWithGit#push!` and `#pull!` call the `git` gem (1.7.0), which runs git
through a shell. If that shell is killed by a signal, its exit status is
`nil`, and the gem raises `NoMethodError: undefined method '>' for nil`. That
error escapes the rescue in `push!`/`pull!` and in the job wrappers, so
`PullAllFromGit` stops without pulling the remaining notebooks. (If only git
is killed, the shell exits with 137 and the gem raises its usual
`Git::GitExecuteError`, which is handled.)

`SyncWithGit` already has a helper that runs git with `Open3` and gets the
full `Process::Status`, including `signaled?` and `termsig`. Moving
`push!` and `pull!` onto it would give one place that handles exit codes,
death by signal ("git was killed by SIGKILL"), and a timeout. The helper's
error message currently uses only stderr; it should also say when git was
killed, since a killed git may write nothing.

### Recover from a sync lock left behind by a killed process

`GitAdapter#with_lock` creates `<arquivo_path>/sync.lock` and deletes it in an
`ensure`. If the process holding it is killed (for example by the
out-of-memory killer), the file stays. Every later sync then waits 30 seconds
and raises `IOError`, until someone deletes the file by hand. The lock file
already contains the holder's PID; `with_lock` could treat a lock whose PID no
longer exists as stale. (Read from the code; not reproduced.)

### Let "Connect & sync" finish an adopt that stopped partway

Adopting a remote checks out the remote's branch, then imports its entries
one at a time, each in its own transaction. If the import stops partway (for
example on an attachment whose checksum doesn't match its YAML), the entries
imported so far stay. Pressing "Connect & sync" again then finds a notebook
that has entries and shares history with the remote, so it pulls. The pull
reports "Already up to date", and the remaining entries are never imported.

The import itself is safe to run again: it skips entries whose files aren't
newer, and attachments that are already attached. Connect should run it again
when an adopt didn't finish, for example by recording that the adopt started
and clearing the record when it completes.

The same gap affects commits made by hand in the notebook's repository: a
pull imports only what the pull itself changed, so those commits are never
imported. A "re-import from disk" action would cover both cases. Until then,
the import can be finished from a Rails console:

```ruby
notebook = Notebook.find_by!(name: "life")
SyncFromDisk.new(notebook.to_folder_path, notebook, override_notebook: true).import_from_arquivo_folder
```

### Report import failures by entry and file instead of failing the request

When adopting a remote, an error other than git's own escapes
`ConnectToRemote` and becomes a 500. For example, an attachment whose bytes
don't match the checksum in its YAML raises `ActiveStorage::IntegrityError`,
and nothing names the entry or file that failed. `ConnectToRemote` should
catch these and report which entry and file the import stopped at.

`SyncFromDisk#import_from_arquivo_folder` also calls `binding.pry` when an
entry's YAML can't be parsed. In the development server, which runs with a
terminal, that stops the import (and the request) waiting for a debugger.
It should raise an error naming the file instead.

## Elsewhere

### Name exported attachment files so two attachments can't overwrite each other

`SyncToDisk#export_blob!` writes each attachment to
`<entry>/files/<original filename>`. When an entry has two attachments with
the same filename (pasted screenshots are often all called `image.png`), the
second overwrites the first. The YAML files still describe both, so importing
that entry fails on the overwritten one, and its bytes are gone from the
repository. Writing attachments under a name that can't collide (for example,
prefixed with the attachment's position or its blob key) would fix new
exports; existing repositories keep the damage.

### Stop the settings form from renaming notebooks

`NotebooksController#update` still permits `:name`. Entries, tags, and other
records refer to their notebook by name, and the notebook's folder is named
after it, so a rename would orphan all of them. Either stop permitting
`:name`, or implement renaming properly.

### Make `ApplicationController#current_notebook` return the notebook

The method's last expression assigns to the session, so the first call in a
request returns the notebook's name (a String), not the notebook. Callers that
use its return value instead of `@current_notebook` get a String.

### Limit `resources :notebooks` to the actions that exist

`resources :notebooks` defines `index` and `show` routes, which have no
actions, and those routes shadow `/notebooks/...` paths for an owner named
"notebooks". `only: [:new, :create, :update]` would remove both problems.
