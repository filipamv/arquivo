require "socket"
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

        # git-receive-pack serves a push; git-upload-pack serves a pull.
        assert_ssh_connections_use(identity, ssh_log, "git-receive-pack")
        assert_ssh_connections_use(identity, ssh_log, "git-upload-pack")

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

  test "f. connecting to an empty remote pushes the notebook" do
    if Arquivo.static?
      return
    end

    enable_local_sync do |tmpdir|
      remote_path = File.join(tmpdir, "remote.git")
      remote = create_bare_remote(remote_path)
      # Created outside with_fake_ssh, so its repository is set up for the real
      # ssh: only Connect re-applying the notebook's settings reaches the fake.
      notebook = Notebook.create!(name: "work", remote: "ssh://fakehost#{remote_path}")

      with_fake_ssh do |ssh_log|
        connect(notebook)

        assert_select ".flash", /Pushed/
        local = Git.open(notebook.to_folder_path)
        assert_equal local.revparse("HEAD"), remote.revparse(local.current_branch)
        assert_ssh_connections_use(notebook.identity, ssh_log, "git-receive-pack")
      end
    end
  end

  test "g. connecting a fresh notebook to a remote with history adopts it" do
    if Arquivo.static?
      return
    end

    enable_local_sync do |tmpdir|
      remote_path = File.join(tmpdir, "remote.git")
      remote = create_bare_remote(remote_path, branch: "main")
      identifiers = seed_remote(remote_path, name: "elsewhere", bodies: ["first", "second"], branch: "main",
                                arquivo_path: File.join(tmpdir, "elsewhere"))

      with_fake_ssh do |ssh_log|
        notebook = Notebook.create!(name: "work", remote: "ssh://fakehost#{remote_path}")

        assert_no_difference "Notebook.count" do
          connect(notebook)
        end

        assert_select ".flash", /2 entries/
        assert_equal "work", notebook.reload.name
        assert_equal identifiers.sort, notebook.entries.pluck(:identifier).sort
        assert_equal identifiers.size, Entry.count
        local = Git.open(notebook.to_folder_path)
        assert_equal "main", local.current_branch
        assert_equal remote.revparse("main"), local.revparse("HEAD")

        # ls-remote and fetch both run git-upload-pack on the remote.
        assert_ssh_connections_use(notebook.identity, ssh_log, "git-upload-pack", count: 2)
      end
    end
  end

  test "h. connecting a notebook with entries to an unrelated remote changes nothing" do
    if Arquivo.static?
      return
    end

    enable_local_sync do |tmpdir|
      remote_path = File.join(tmpdir, "remote.git")
      create_bare_remote(remote_path)
      seed_remote(remote_path, name: "elsewhere", bodies: ["theirs"], branch: "master",
                  arquivo_path: File.join(tmpdir, "elsewhere"))
      notebook = Notebook.create!(name: "work", remote: remote_path)
      notebook.entries.create!(body: "ours")
      local = Git.open(notebook.to_folder_path)
      log_before = local.log.map(&:sha)
      entries_before = notebook.entries.pluck(:identifier, :body)

      connect(notebook)

      # Not git's own "refusing to merge unrelated histories": connect must
      # decide not to pull, rather than try and fail.
      assert_select ".flash.flash-error", /can't merge unrelated histories/
      assert_equal log_before, Git.open(notebook.to_folder_path).log.map(&:sha)
      assert_equal entries_before, notebook.entries.pluck(:identifier, :body)
      assert_equal entries_before.size, Entry.count
    end
  end

  test "i. connecting again pulls the remote's new entries and pushes local ones" do
    if Arquivo.static?
      return
    end

    enable_local_sync do |tmpdir|
      remote_path = File.join(tmpdir, "remote.git")
      remote = create_bare_remote(remote_path)
      notebook = Notebook.create!(name: "work", remote: remote_path)
      connect(notebook)
      assert_select ".flash", /Pushed/

      # Another install, where this notebook is called "elsewhere", clones the
      # remote and pushes a new entry. Its rows share this test's database, so
      # it saves without syncing and its syncer writes to its own folder.
      other_arquivo_path = File.join(tmpdir, "elsewhere")
      other = Notebook.create!(name: "elsewhere", skip_local_sync: true)
      Git.clone(remote_path, "elsewhere", path: File.join(other_arquivo_path, "notebooks"))
      other_syncer = SyncWithGit.new(other, other_arquivo_path)
      theirs = other.entries.create!(body: "written elsewhere", skip_local_sync: true)
      other_syncer.sync_entry!(theirs)
      other_syncer.push!

      ours = notebook.entries.create!(body: "written here")

      connect(notebook)

      assert_select ".flash", /Synced/
      assert_equal [ours.identifier, theirs.identifier].sort, notebook.entries.pluck(:identifier).sort
      local = Git.open(notebook.to_folder_path)
      assert_equal local.revparse("HEAD"), remote.revparse(local.current_branch)

      # The other install edits its entry. Its file names the "elsewhere"
      # notebook, but pulling the edit must keep the entry in this one.
      other_syncer.pull!
      theirs.update!(body: "edited elsewhere")
      other_syncer.sync_entry!(theirs)
      other_syncer.push!

      connect(notebook)

      assert_select ".flash", /Synced/
      assert_equal "edited elsewhere", notebook.entries.find_by!(identifier: theirs.identifier).body
    end
  end

  test "j. connecting to an unreachable remote shows git's error" do
    if Arquivo.static?
      return
    end

    enable_local_sync do |tmpdir|
      notebook = Notebook.create!(name: "work", remote: File.join(tmpdir, "missing.git"))

      connect(notebook)

      assert_select ".flash.flash-error", /does not appear to be a git repository/
    end
  end

  test "connecting a notebook without a remote asks for one" do
    if Arquivo.static?
      return
    end

    enable_local_sync do
      notebook = Notebook.create!(name: "work")

      connect(notebook)

      assert_select ".flash.flash-error", /Add a remote/
      assert_empty Git.open(notebook.to_folder_path).remotes
    end
  end

  test "connecting a notebook saved with an HTTPS remote asks for its SSH address" do
    if Arquivo.static?
      return
    end

    enable_local_sync do
      notebook = Notebook.create!(name: "work")
      # Saved before HTTPS remotes were refused; the validation would stop it now.
      notebook.update_column(:remote, "https://github.com/you/notes.git")

      connect(notebook)

      assert_select ".flash.flash-error", /SSH address/
      assert_empty Git.open(notebook.to_folder_path).remotes
    end
  end

  test "git fails instead of prompting for a username and password" do
    if Arquivo.static?
      return
    end

    enable_local_sync do
      with_http_remote_requiring_a_password do |url|
        notebook = Notebook.create!(name: "work")
        notebook.update_column(:remote, url)
        notebook.sync_git_settings!

        error = assert_raises(SyncWithGit::Error) { SyncWithGit.new(notebook).pull! }
        # Without a terminal, git's prompt fails anyway ("No such device or
        # address"); in the development server, which has one, it waits for
        # an answer that never comes.
        assert_match(/terminal prompts disabled/, error.message)
      end
    end
  end

  private

  # Serves every request with a 401 asking for HTTP Basic credentials, which
  # makes git ask for a username, and yields a remote URL pointing at it.
  def with_http_remote_requiring_a_password
    server = TCPServer.new("127.0.0.1", 0)
    responder = Thread.new do
      loop do
        client = server.accept
        while (line = client.gets) && line != "\r\n"; end
        client.write "HTTP/1.1 401 Unauthorized\r\nWWW-Authenticate: Basic realm=\"notes\"\r\n" \
                     "Content-Length: 0\r\nConnection: close\r\n\r\n"
        client.close
      end
    end
    yield "http://127.0.0.1:#{server.addr[1]}/you/notes.git"
  ensure
    responder&.kill
    server&.close
  end

  # Presses "Connect & sync" and follows the redirect to the settings page.
  def connect(notebook)
    post connect_notebook_path(owner: notebook.owner, notebook: notebook)
    assert_redirected_to settings_path(notebook)
    follow_redirect!
  end

  # Checks that every ssh connection git made for `service`
  # (git-upload-pack to read, git-receive-pack to push) used the identity.
  def assert_ssh_connections_use(identity, ssh_log, service, count: nil)
    invocations = fake_ssh_invocations(ssh_log)
    connections = invocations.select { |argv| argv.last.start_with?(service) }
    refute_empty connections, "expected git to run #{service} over ssh; ssh saw: #{invocations}"
    assert_equal count, connections.size, "ssh saw: #{invocations}" if count

    connections.each do |argv|
      options = argv.each_cons(2).to_a
      assert_includes options, ["-i", identity.key_path]
      assert_includes options, ["-o", "StrictHostKeyChecking=accept-new"]
      assert_includes options, ["-o", "UserKnownHostsFile=#{identity.known_hosts_path}"]
    end
  end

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
