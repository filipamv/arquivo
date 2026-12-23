require 'test_helper'

class GitIdentityTest < ActiveSupport::TestCase
  test "generates an Ed25519 key pair on disk that ssh will accept" do
    Dir.mktmpdir do |dir|
      identity = GitIdentity.new(Notebook.create!(name: "work"), dir)
      refute identity.exists?

      identity.generate!

      assert identity.exists?
      assert_equal 0600, File.stat(identity.key_path).mode & 0777
      assert_match(/\Assh-ed25519 \S+ arquivo-work\z/, identity.public_key)
      # ssh-keygen -y refuses a private key that others can read.
      derived = IO.popen(["ssh-keygen", "-y", "-f", identity.key_path], &:read)
      assert_equal identity.public_key.split.take(2), derived.split.take(2)
    end
  end

  test "generating replaces a key already on disk" do
    Dir.mktmpdir do |dir|
      identity = GitIdentity.new(Notebook.create!(name: "work"), dir)
      FileUtils.mkdir_p(identity.identities_path)
      File.write(identity.key_path, "left over from an earlier database\n")
      File.write(identity.public_key_path, "ssh-ed25519 AAAAleftover leftover\n")

      identity.generate!

      refute_includes File.read(identity.key_path), "left over"
      assert_match(/\Assh-ed25519 \S+ arquivo-work\z/, identity.public_key)
    end
  end

  test "describes the key by its public key and fingerprint" do
    Dir.mktmpdir do |dir|
      identity = GitIdentity.new(Notebook.create!(name: "work"), dir)
      identity.generate!

      key_blob = Base64.decode64(File.read(identity.public_key_path).split[1])
      expected_fingerprint = "SHA256:" + Base64.strict_encode64(Digest::SHA256.digest(key_blob)).delete("=")
      assert_equal expected_fingerprint, identity.fingerprint
    end
  end

  test "a notebook without a key has no public key or fingerprint" do
    Dir.mktmpdir do |dir|
      identity = GitIdentity.new(Notebook.create!(name: "work"), dir)

      refute identity.exists?
      assert_nil identity.public_key
      assert_nil identity.fingerprint
    end
  end

  test "ssh reads the key and known hosts paths from the ssh command intact, even with spaces" do
    Dir.mktmpdir do |dir|
      identity = GitIdentity.new(Notebook.create!(name: "work"), File.join(dir, "my arquivo"))
      # ssh ignores -i when the file is missing, so the key must be on disk.
      identity.generate!

      # git runs core.sshCommand through a shell; `ssh -G` prints the
      # configuration ssh resolved from its arguments without connecting.
      output, errors, _status = Open3.capture3("sh", "-c", "#{identity.ssh_command} -G fakehost")
      resolved = output.lines.map { |line| line.chomp.split(" ", 2) }

      assert_includes resolved, ["identityfile", identity.key_path], errors
      assert_includes resolved, ["userknownhostsfile", identity.known_hosts_path], errors
      assert_includes resolved, ["stricthostkeychecking", "accept-new"], errors
      assert_includes resolved, ["identitiesonly", "yes"], errors
      # Connecting runs inside a web request: ssh must fail rather than wait
      # for a passphrase, a password, or an unresponsive host.
      assert_includes resolved, ["batchmode", "yes"], errors
      assert_includes resolved, ["connecttimeout", "10"], errors
    end
  end
end
