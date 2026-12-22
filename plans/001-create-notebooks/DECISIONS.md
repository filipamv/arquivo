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
