require 'test_helper'

class GitIdentityTest < ActiveSupport::TestCase
  test "generates an Ed25519 private key" do
    notebook = Notebook.create!(name: "test", private_key: GitIdentity.generate_private_key("arquivo-test"))

    assert_match(/\Assh-ed25519 \S+ arquivo-test\z/, notebook.identity.public_key)
  end

  test "describes the stored private key by its public key and fingerprint" do
    Dir.mktmpdir do |dir|
      # ssh-keygen writes the matching public key next to the private key,
      # which gives us expected values that don't come from GitIdentity.
      system("ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-C", "oracle", "-f", File.join(dir, "key"), exception: true)
      expected_public_key = File.read(File.join(dir, "key.pub")).strip
      key_blob = Base64.decode64(expected_public_key.split[1])
      expected_fingerprint = "SHA256:" + Base64.strict_encode64(Digest::SHA256.digest(key_blob)).delete("=")

      # Keys pasted into a textarea arrive with CRLF line endings.
      private_key = File.read(File.join(dir, "key")).gsub("\n", "\r\n")
      identity = Notebook.create!(name: "test", private_key: private_key).identity

      assert_equal expected_public_key, identity.public_key
      assert_equal expected_fingerprint, identity.fingerprint
    end
  end

  test "an unreadable private key has no public key or fingerprint" do
    identity = Notebook.create!(name: "test", private_key: "not a key").identity

    assert_nil identity.public_key
    assert_nil identity.fingerprint
  end

  test "ssh reads the key and known hosts paths from the ssh command intact, even with spaces" do
    Dir.mktmpdir do |dir|
      notebook = Notebook.create!(name: "test", private_key: GitIdentity.generate_private_key("arquivo-test"))
      identity = GitIdentity.new(notebook, File.join(dir, "my arquivo"))
      # ssh ignores -i when the file is missing, so the key must be on disk.
      identity.write!

      # git runs core.sshCommand through a shell; `ssh -G` prints the
      # configuration ssh resolved from its arguments without connecting.
      output, errors, _status = Open3.capture3("sh", "-c", "#{identity.ssh_command} -G fakehost")
      resolved = output.lines.map { |line| line.chomp.split(" ", 2) }

      assert_includes resolved, ["identityfile", identity.key_path], errors
      assert_includes resolved, ["userknownhostsfile", identity.known_hosts_path], errors
      assert_includes resolved, ["stricthostkeychecking", "accept-new"], errors
      assert_includes resolved, ["identitiesonly", "yes"], errors
    end
  end

  test "writes the private key where ssh will accept it" do
    Dir.mktmpdir do |dir|
      notebook = Notebook.create!(name: "test", private_key: GitIdentity.generate_private_key("arquivo-test"))
      identity = GitIdentity.new(notebook, dir)

      identity.write!

      assert_equal 0600, File.stat(identity.key_path).mode & 0777
      public_key = IO.popen(["ssh-keygen", "-y", "-f", identity.key_path], &:read).strip
      assert_equal identity.public_key, public_key
    end
  end
end
