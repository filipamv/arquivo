# Connects a notebook to its git remote. What that means depends on both
# sides, so pressing "Connect & sync" is always safe:
#
#   remote unreachable                          -> nothing changes   (:unreachable)
#   remote empty                                -> push the notebook (:pushed)
#   remote has history, notebook has no entries -> adopt the remote  (:adopted)
#   remote and notebook share history           -> pull, then push   (:synced)
#   notebook has entries, histories unrelated   -> nothing changes   (:diverged)
#
# Merging unrelated histories is deliberately unsupported. Three more outcomes
# cover a notebook with no remote (:no_remote), one saved with an HTTPS remote
# before those were refused (:http_remote), and git failing after the remote
# was reached, e.g. a deploy key without write access (:failed). Only git's
# errors become outcomes; anything else, such as an import failing, raises.
class ConnectNotebookWithRemote
  Result = Struct.new(:outcome, :message) do
    def success?
      [:pushed, :adopted, :synced].include?(outcome)
    end
  end

  attr_reader :notebook

  def self.connect!(notebook)
    new(notebook).connect!
  end

  def initialize(notebook)
    @notebook = notebook
  end

  def connect!
    if notebook.remote.blank?
      return Result.new(:no_remote, "Add a remote to this notebook before connecting it.")
    end

    # Notebooks saved before HTTPS remotes were refused may still have one.
    if notebook.http_remote?
      return Result.new(:http_remote, "#{notebook.remote} is an HTTPS address, and Arquivo connects with the " \
                                      "notebook's SSH key. Change the remote to the repository's SSH address, " \
                                      "such as git@github.com:you/notes.git.")
    end

    syncer = SyncWithGit.new(notebook)
    # Rewrites origin, the key, and the ssh command from the notebook's
    # settings, which also brings repositories set up by older versions of
    # Arquivo up to date.
    syncer.setup_git_remote_and_key!

    begin
      refs = syncer.remote_refs
    rescue SyncWithGit::Error => e
      return Result.new(:unreachable, "Couldn't reach #{notebook.remote}: #{e.message}")
    end

    branch = refs.default_branch

    if refs.empty?
      syncer.push!
      Result.new(:pushed, "Pushed this notebook to #{notebook.remote}, which was empty.")
    elsif branch.nil?
      Result.new(:failed, "Couldn't tell which branch of #{notebook.remote} to use, so nothing was changed.")
    elsif notebook.entries.none?
      syncer.adopt_remote!(branch)
      Result.new(:adopted, "Copied #{notebook.entries.count} entries from the #{branch} branch of #{notebook.remote}.")
    elsif syncer.shares_history_with_remote?(branch)
      syncer.pull!
      syncer.push!
      Result.new(:synced, "Synced with #{notebook.remote}.")
    else
      Result.new(:diverged, "#{notebook.remote} has history unrelated to this notebook's, and this notebook " \
                            "already has entries. Arquivo can't merge unrelated histories, so nothing was changed.")
    end
  rescue SyncWithGit::Error => e
    Result.new(:failed, "Syncing with #{notebook.remote} failed: #{e.message}")
  end
end
