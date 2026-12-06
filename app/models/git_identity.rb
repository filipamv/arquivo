require "open3"
require "shellwords"

# A notebook's SSH identity: the private key stored on the notebook, the copy
# of it on disk that ssh reads, and the ssh command git uses to reach the
# notebook's remote. Every git operation that talks to the remote (push,
# pull, ls-remote, fetch) runs through the same core.sshCommand, so building
# it lives here rather than in each caller.
class GitIdentity
  attr_reader :notebook, :arquivo_path

  def self.generate_private_key(comment)
    Dir.mktmpdir do |dir|
      key_path = File.join(dir, "key")
      _out, err, status = Open3.capture3("ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-C", comment, "-f", key_path, stdin_data: "")
      raise "ssh-keygen failed: #{err}" unless status.success?

      File.read(key_path)
    end
  end

  def initialize(notebook, arquivo_path = nil)
    @notebook = notebook
    @arquivo_path = arquivo_path || Setting.get(:arquivo, :arquivo_path)
  end

  def identities_path
    File.join(arquivo_path, ".identities")
  end

  def key_path
    File.join(identities_path, "notebook-#{notebook.id}.key")
  end

  # Shared by every notebook: host keys belong to the host, not the notebook.
  def known_hosts_path
    File.join(identities_path, "known_hosts")
  end

  def write!
    FileUtils.mkdir_p(identities_path)
    write_private_key(key_path)
  end

  # Returns nil when the stored key can't be read, e.g. a malformed or
  # passphrase-protected key pasted into the settings form.
  def public_key
    return @public_key if defined?(@public_key)

    @public_key = if notebook.private_key.present?
      Dir.mktmpdir do |dir|
        path = File.join(dir, "key")
        write_private_key(path)
        # -P "" makes ssh-keygen fail on a passphrase-protected key instead of
        # prompting for the passphrase.
        capture("ssh-keygen", "-y", "-P", "", "-f", path)&.strip
      end
    end
  end

  # The SHA256 fingerprint, in the form GitHub lists next to deploy keys.
  def fingerprint
    return nil if public_key.nil?

    capture("ssh-keygen", "-l", "-f", "-", stdin_data: public_key)&.split&.second
  end

  # git runs core.sshCommand through a shell, so every path is escaped.
  # accept-new trusts a host's key the first time we see it and refuses a
  # changed key afterwards; known_hosts lives with our keys rather than in the
  # user's ~/.ssh.
  def ssh_command
    [
      Rails.application.config.x.ssh_binary.shellescape,
      "-i #{key_path.shellescape}",
      "-o IdentitiesOnly=yes",
      "-o StrictHostKeyChecking=accept-new",
      "-o UserKnownHostsFile=#{known_hosts_path.shellescape}",
    ].join(" ")
  end

  private

  # ssh refuses private keys that other users can read, and keys pasted into a
  # textarea arrive with CRLF line endings and sometimes no final newline.
  def write_private_key(path)
    key = notebook.private_key.encode(universal_newline: true).chomp + "\n"
    File.open(path, "w", 0600) { |f| f.write(key) }
    File.chmod(0600, path)
  end

  def capture(*command, stdin_data: "")
    out, _err, status = Open3.capture3(*command, stdin_data: stdin_data)
    out if status.success?
  end
end
