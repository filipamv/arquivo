require 'test_helper'

class NotebookRemoteTest < ActionDispatch::IntegrationTest
  test "push and pull reach the remote through ssh with the notebook's key" do
    if Arquivo.static?
      return
    end

    enable_local_sync do |tmpdir|
      remote_path = File.join(tmpdir, "remote.git")
      remote = create_bare_remote(remote_path)

      with_fake_ssh do |ssh_log|
        notebook = Notebook.create!(name: "test-notebook", remote: "ssh://fakehost#{remote_path}")
        identity = notebook.identity

        notebook.push_to_git!
        notebook.pull_from_git!

        invocations = fake_ssh_invocations(ssh_log)
        # git-receive-pack serves a push; git-upload-pack serves a pull.
        ["git-receive-pack", "git-upload-pack"].each do |service|
          connections = invocations.select { |argv| argv.last.start_with?(service) }
          refute_empty connections, "expected git to run #{service} over ssh; ssh saw: #{invocations}"

          connections.each do |argv|
            options = argv.each_cons(2).to_a
            assert_includes options, ["-i", identity.key_path]
            assert_includes options, ["-o", "StrictHostKeyChecking=accept-new"]
            assert_includes options, ["-o", "UserKnownHostsFile=#{identity.known_hosts_path}"]
          end
        end

        # The fake ran git's commands for real, so the push arrived.
        local = Git.open(notebook.to_folder_path)
        assert_equal local.revparse("HEAD"), remote.revparse(local.current_branch)
      end
    end
  end

  test "push and pull raise git's error, and their background callers log it instead" do
    if Arquivo.static?
      return
    end

    enable_local_sync do |tmpdir|
      notebook = Notebook.create!(name: "test-notebook", remote: File.join(tmpdir, "missing.git"))
      notebook.sync_git_settings!
      syncer = SyncWithGit.new(notebook)

      error = assert_raises(SyncWithGit::Error) { syncer.push! }
      assert_match(/does not appear to be a git repository/, error.message)
      error = assert_raises(SyncWithGit::Error) { syncer.pull! }
      assert_match(/does not appear to be a git repository/, error.message)

      # PushToGitJob and PullAllFromGit call these; one notebook's failure
      # must not stop the job from reaching the others.
      assert_nothing_raised { notebook.push_to_git! }
      assert_nothing_raised { notebook.pull_from_git! }
    end
  end

  test "creating a notebook generates its key and points git's ssh command at it" do
    if Arquivo.static?
      return
    end

    enable_local_sync do
      notebook = Notebook.create!(name: "test-notebook")

      identity = notebook.identity
      assert_match(/\Assh-ed25519 \S+ arquivo-test-notebook\z/, identity.public_key)
      assert_equal identity.ssh_command, Git.open(notebook.to_folder_path).config("core.sshCommand")
    end
  end

  test "a notebook created before keys were generated gets an ssh command once it has a key" do
    if Arquivo.static?
      return
    end

    enable_local_sync do
      notebook = Notebook.create!(name: "test-notebook", skip_local_sync: true)
      notebook.skip_local_sync = false
      notebook.initialize_git
      repo = Git.open(notebook.to_folder_path)

      # ssh ignores -i for a missing key and falls back to the user's own keys.
      notebook.sync_git_settings!
      assert_nil repo.config["core.sshcommand"]

      identity = notebook.identity
      identity.generate!
      notebook.sync_git_settings!
      assert_equal identity.ssh_command, repo.config("core.sshCommand")
    end
  end

  test "the remote's default branch is the one its HEAD names" do
    if Arquivo.static?
      return
    end

    enable_local_sync do |tmpdir|
      remote_path = File.join(tmpdir, "remote.git")
      create_bare_remote(remote_path, branch: "main")
      notebook = Notebook.create!(name: "work", remote: remote_path)
      notebook.sync_git_settings!
      syncer = SyncWithGit.new(notebook)

      assert syncer.remote_refs.empty?

      seed_remote(remote_path, name: "elsewhere", bodies: ["hello"], branch: "main",
                  arquivo_path: File.join(tmpdir, "elsewhere"))
      # Another branch at the same commit: matching HEAD's commit alone can't
      # tell the two apart, and "aaa" sorts first.
      system("git", "--git-dir", remote_path, "branch", "aaa", "main", exception: true)

      refs = syncer.remote_refs
      assert_equal ["aaa", "main"], refs.branches.keys.sort
      assert_equal "main", refs.default_branch
    end
  end

  test "adopting refuses a remote that isn't an Arquivo notebook" do
    if Arquivo.static?
      return
    end

    enable_local_sync do |tmpdir|
      remote_path = File.join(tmpdir, "remote.git")
      create_bare_remote(remote_path, branch: "main")
      plain_path = File.join(tmpdir, "plain")
      system("git", "init", "--quiet", "--initial-branch=main", plain_path, exception: true)
      File.write(File.join(plain_path, "README.md"), "# Not a notebook\n")
      system("git", "-C", plain_path, "add", "README.md", exception: true)
      system("git", "-C", plain_path, "commit", "--quiet", "-m", "readme", exception: true)
      system("git", "-C", plain_path, "push", "--quiet", remote_path, "main", exception: true)

      notebook = Notebook.create!(name: "work", remote: remote_path)
      notebook.sync_git_settings!
      local = Git.open(notebook.to_folder_path)
      head_before = local.revparse("HEAD")
      branch_before = local.current_branch

      error = assert_raises(SyncWithGit::Error) { SyncWithGit.new(notebook).adopt_remote!("main") }
      assert_match(/notebook\.yaml/, error.message)

      assert_equal head_before, local.revparse("HEAD")
      assert_equal branch_before, local.current_branch
      assert_equal 0, Entry.count
    end
  end

  test "a notebook shares history with a remote it pushed to, not with an unrelated one" do
    if Arquivo.static?
      return
    end

    enable_local_sync do |tmpdir|
      related_path = File.join(tmpdir, "related.git")
      create_bare_remote(related_path)
      notebook = Notebook.create!(name: "work", remote: related_path)
      notebook.sync_git_settings!
      syncer = SyncWithGit.new(notebook)
      syncer.push!
      branch = Git.open(notebook.to_folder_path).current_branch

      assert syncer.shares_history_with_remote?(branch)

      unrelated_path = File.join(tmpdir, "unrelated.git")
      create_bare_remote(unrelated_path, branch: branch)
      seed_remote(unrelated_path, name: "elsewhere", bodies: ["hello"], branch: branch,
                  arquivo_path: File.join(tmpdir, "elsewhere"))
      notebook.update!(remote: unrelated_path)
      notebook.sync_git_settings!

      refute syncer.shares_history_with_remote?(branch)
    end
  end

  private

  # Not Git.init(path, bare: true): the git gem puts that bare repository in
  # path/.git rather than in path.
  def create_bare_remote(path, branch: "master")
    system("git", "init", "--quiet", "--bare", "--initial-branch=#{branch}", path, exception: true)
    Git.bare(path)
  end

  # Seeds a remote the way another Arquivo install would: a notebook called
  # `name`, with one entry per body, committed and pushed to `branch`. That
  # install's database is not this one, so its rows are deleted afterwards
  # and only the remote keeps its notebook. Returns the entries' identifiers.
  def seed_remote(remote_path, name:, bodies:, branch:, arquivo_path:)
    other = Notebook.create!(name: name, skip_local_sync: true)
    identifiers = bodies.map { |body| other.entries.create!(body: body, skip_local_sync: true).identifier }

    syncer = SyncWithGit.new(other, arquivo_path)
    syncer.init!
    syncer.sync!
    repo_path = other.to_folder_path(arquivo_path)
    system("git", "-C", repo_path, "branch", "--quiet", "-M", branch, exception: true)
    system("git", "-C", repo_path, "push", "--quiet", remote_path, branch, exception: true)

    Entry.where(notebook: name).delete_all
    other.delete
    identifiers
  end
end
