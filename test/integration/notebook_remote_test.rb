require 'test_helper'

class NotebookRemoteTest < ActionDispatch::IntegrationTest
  test "push and pull reach the remote through ssh with the notebook's key" do
    if Arquivo.static?
      return
    end

    enable_local_sync do |tmpdir|
      remote_path = File.join(tmpdir, "remote.git")
      # Not Git.init(remote_path, bare: true): the git gem puts that bare
      # repository in remote.git/.git rather than in remote.git.
      system("git", "init", "--quiet", "--bare", remote_path, exception: true)
      remote = Git.bare(remote_path)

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
end
