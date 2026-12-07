require "open3"

# Every notebook gets stored locally in our git repo, which is handled by this
# class. SyncWithGit, given a notebook and optionally an entry, will write its
# contents into the local git repo and push them or pull them as appropriate.
#
# At present, it also acts as a thin presenter to the GitAdapter.
#
# It is the responsibility of the methods calling this class to check
# and see if !Rails.application.config.skip_local_sync is true
class SyncWithGit
  # Raised when talking to the remote fails. The message is git's own output,
  # so it can be shown to whoever asked for the sync.
  class Error < StandardError; end

  # What a remote has: its branches (name => commit) and the branch its HEAD
  # names, which is the one to adopt or sync with.
  RemoteRefs = Struct.new(:branches, :default_branch) do
    def empty?
      branches.empty?
    end
  end

  attr_reader :arquivo_path, :notebook, :notebook_path, :git_adapter

  def initialize(notebook, arquivo_path = nil)
    @notebook = notebook
    @notebook_path = @notebook.to_folder_path(arquivo_path)
    @arquivo_path = arquivo_path || File.dirname(@notebook_path, 2)

    @git_adapter = GitAdapter.new(@arquivo_path)
  end

  def clone!(remote)
    FileUtils.mkdir_p(notebook_path)
    repo = Git.clone(remote, path: notebook_path)
    setup_git_config(repo)
  end

  # We need to "init" a repo and set up the appropriate git attributes
  # and custom merge driver in order to resolve conflicts appropriately.
  # TODO: Document this elsewhere? And more appropriately.
  def init!
    git_adapter.with_lock do
      repo = git_adapter.open_repo(notebook.to_folder_path(arquivo_path))


      FileUtils.cp(File.join(Rails.root, "lib", "assets", "git_defaults", ".gitattributes"), notebook_path)
      FileUtils.cp_r(File.join(Rails.root, "lib", "assets", "git_defaults", "script"), notebook_path)
      setup_git_config(repo)

      git_adapter.add_and_commit!(repo, notebook_path, "initialized repo with default settings")
    end
  end

  def setup_git_config(repo)
    repo.config("merge.newest-wins.name", "newest-wins")
    repo.config("merge.newest-wins.driver", "script/newest-wins.rb %O %A %B")
    repo.config("merge.newest-wins.recursive", "text")
    repo.config("pull.rebase", "false")
  end

  def setup_git_remote_and_key!
    git_adapter.with_lock do
      repo = git_adapter.open_repo(notebook_path)

      if notebook.remote.present?
        if repo.remotes.map(&:name).include?("origin")
          repo.remove_remote("origin")
        end

        repo.add_remote("origin", notebook.remote)
      end

      identity = notebook.identity(arquivo_path)
      if identity.exists?
        repo.config("core.sshCommand", identity.ssh_command)
      end
    end
  end

  # These primitives run the git CLI in the notebook's repository rather than
  # through the git gem: the gem's ls_remote runs outside any repository, so
  # the notebook's core.sshCommand wouldn't apply, and its errors mix the
  # command line into git's output.

  def remote_refs
    branches = {}
    head_branch = head_commit = nil

    # --symref adds a "ref: refs/heads/<name>\tHEAD" line naming the branch
    # HEAD points at, which matching HEAD's commit can't do when two branches
    # point at the same commit.
    git!("ls-remote", "--symref", "origin").each_line do |line|
      left, ref = line.chomp.split("\t", 2)
      if ref == "HEAD" && left.start_with?("ref: refs/heads/")
        head_branch = left.delete_prefix("ref: refs/heads/")
      elsif ref == "HEAD"
        head_commit = left
      elsif ref.start_with?("refs/heads/")
        branches[ref.delete_prefix("refs/heads/")] = left
      end
    end

    # For servers that don't report HEAD's branch, fall back to its commit.
    default_branch = head_branch if branches.key?(head_branch)
    default_branch ||= branches.keys.sort.find { |name| branches[name] == head_commit }
    RemoteRefs.new(branches, default_branch)
  end

  def shares_history_with_remote?(branch)
    git_adapter.with_lock do
      git!("fetch", "origin", branch)
      _out, err, status = git("merge-base", "HEAD", "origin/#{branch}")
      # merge-base exits with 1 when the two have no common ancestor.
      raise Error, err.strip unless status.success? || status.exitstatus == 1

      status.success?
    end
  end

  # Replaces this notebook's history with the remote's branch and imports the
  # remote's entries into this notebook. Whatever the local branch held is
  # discarded, so this is only for notebooks with no entries yet.
  def adopt_remote!(branch)
    git_adapter.with_lock do
      git!("fetch", "origin", branch)

      # Without notebook.yaml the remote isn't an Arquivo notebook. Refuse
      # before touching the local branch, rather than import arbitrary files.
      _out, _err, status = git("cat-file", "-e", "origin/#{branch}:notebook.yaml")
      unless status.success?
        raise Error, "#{branch} has no notebook.yaml, so it isn't an Arquivo notebook."
      end

      git!("checkout", "-B", branch, "origin/#{branch}")
      setup_git_config(git_adapter.open_repo(notebook_path))

      # The remote's files name the notebook they were written in, which may
      # have had another name; the entries belong to this notebook.
      # Passing the notebook also stops SyncFromDisk from creating one from
      # the remote's notebook.yaml, and it imports entries without committing
      # or pushing each one.
      SyncFromDisk.new(notebook_path, notebook, override_notebook: true).import_from_arquivo_folder
    end
  end

  def sync_entry!(entry)
    raise "wtf" if notebook != entry.parent_notebook

    git_adapter.with_lock do
      exporter = SyncToDisk.new(notebook, arquivo_path)
      if entry.destroyed?
        exporter.delete_entry!(entry)
      else
        entry_folder_path = exporter.export_entry!(entry)
      end

      # TODO: if destroyed? should prob remove the file path and not add it.
      # by sheer coincidence adding the directory works, i suspect because
      # it tries adding the root folder as a whole. this behaviour is Mostly
      # Fine but will have weird side effects, like adding other files in the
      # directory in this commit
      repo = git_adapter.open_repo(notebook.to_folder_path(arquivo_path))
      git_adapter.add_and_commit!(repo, entry_folder_path, entry.identifier)
    end
  end

  def sync!(msg_suffix = nil)
    git_adapter.with_lock do
      exporter = SyncToDisk.new(notebook, arquivo_path)
      exporter.export!

      if msg_suffix
        commit_msg = "import from #{msg_suffix}"
      else
        commit_msg = "#{notebook} notebook import"
      end

      repo = git_adapter.open_repo(notebook.to_folder_path(arquivo_path))
      git_adapter.add_and_commit!(repo, notebook.to_folder_path(arquivo_path), commit_msg)
    end
  end

  def entry_log(entry)
    if !File.exist?(notebook.to_folder_path(arquivo_path))
      return []
    else
      repo = git_adapter.open_repo(notebook.to_folder_path(arquivo_path))
      full_file_path = entry.to_full_file_path(arquivo_path)

      if File.exist?(full_file_path)
        repo.log.path(full_file_path).map { |c| [c.sha, c.date] }
      else
        []
      end
    end
  end

  def get_revision(entry, sha)
    repo = git_adapter.open_repo(notebook.to_folder_path(arquivo_path))
    full_file_path = entry.to_full_file_path(arquivo_path)

    if File.exist?(full_file_path)
      repo.object("#{sha}:#{entry.to_relative_file_path}").contents
    else
      nil
    end
  end

  # -- experimental
  def push!
    Arquivo.logger.debug "Locking git repo on #{notebook_path}"
    git_adapter.with_lock do
      begin
        Arquivo.logger.debug "Opening git repo on #{notebook_path}"
        repo = git_adapter.open_repo(notebook.to_folder_path(arquivo_path))
        # if a branch is not provided it defaults to 'master' which breaks now
        # that we're in a 'main' branch world
        Arquivo.logger.debug "Pushing #{repo.current_branch}"
        repo.push('origin', repo.current_branch)
      rescue Git::GitExecuteError => e
        Arquivo.logger.debug "Push Failure:\n#{e.message}"
        raise Error, git_output(e)
      end
    end
  end

  # Entries in this notebook's repository belong to this notebook, even when
  # their files name another one: after adopting a remote, other installs may
  # call the same notebook something else. Without override_notebook, pulling
  # an edit to such an entry would move it to the other install's notebook.
  def pull!(override_notebook: true)
    result = nil
    git_adapter.with_lock do
      begin
        repo = git_adapter.open_repo(notebook_path)

        # merging will fail without these settings, which have to be reset on
        # every clone of the repo. in the future, maybe find a way to save this
        # step via some kind of detection?
        setup_git_config(repo)

        last_commit = git_adapter.latest_commit(repo)
        # if the repo is brand new, there may not be a commit to pull, so check if nil
        if last_commit

          # i set this association up before i finished writing the code
          # so it may not actually be necessary to save it but in the meantime
          # it can't hurt to keep track:
          sync = notebook.sync_states.find_by(sha: last_commit)
          if sync.nil?
            notebook.sync_states.create(sha: last_commit)
          end
        end

        Arquivo.logger.debug "Pulling #{notebook.name}…"
        result = repo.pull("origin", repo.current_branch)

        # TODO:
        # something fucky happens when there's a merge onflict and the merge strategy isn't configured; it fetches from the repo but doesn't actually do the merging. maybe some flag the library passes down? maybe just do fetch, merge steps separately.
        case result
        when /Already up to date\./
          Arquivo.logger.debug "pull do nothing, hooray!"
        else
          Arquivo.logger.debug "time to sync. message received:\n#{result}"
          syncer = SyncFromDisk.new(notebook_path, notebook,
                                    override_notebook: override_notebook)

          deleted, changed = git_adapter.changed_yaml_since(repo, last_commit)

          syncer.import_and_sync!(deleted: deleted, changed: changed)
        end

      rescue Git::GitExecuteError => e
        Arquivo.logger.debug "Pull Failure:\n#{e.message}"
        raise Error, git_output(e)
      end
    end

    result
  end
  # -- end experimental

  private

  def git(*args)
    Open3.capture3("git", "-C", notebook_path, *args)
  end

  def git!(*args)
    out, err, status = git(*args)
    raise Error, (err.presence || out).strip unless status.success?

    out
  end

  # The git gem's error message is the whole command line, then " 2>&1:",
  # then git's output; only the output means anything to a person.
  def git_output(error)
    error.message.split(" 2>&1:", 2).last.strip
  end
end
