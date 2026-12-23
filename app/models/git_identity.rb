require "open3"
require "shellwords"

# Manages SSH keys for notebooks.
class GitIdentity
  attr_reader :notebook, :arquivo_path

  def initialize(notebook, arquivo_path = nil)
    @notebook = notebook
    @arquivo_path = arquivo_path || Setting.get(:arquivo, :arquivo_path)
  end

  def identities_path
    File.join(arquivo_path, ".identities")
  end

  # Integer() keeps the path to digits, and fails for an unsaved notebook
  # instead of naming the file "notebook-.key".
  def key_path
    File.join(identities_path, "notebook-#{Integer(notebook.id)}.key")
  end

  def public_key_path
    "#{key_path}.pub"
  end

  # Shared by every notebook: host keys belong to the host, not the notebook.
  def known_hosts_path
    File.join(identities_path, "known_hosts")
  end

  def exists?
    File.exist?(key_path)
  end

  # Always replaces the files: a key left on disk by an earlier database
  # belonged to a different notebook with the same id, and may be registered
  # on that notebook's remote. (ssh-keygen would also stop to ask before
  # overwriting.)
  def generate!
    FileUtils.mkdir_p(identities_path)
    FileUtils.rm_f([key_path, public_key_path])
    _out, err, status = Open3.capture3("ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-C", "arquivo-#{notebook.name}",
                                       "-f", key_path, stdin_data: "")
    raise "ssh-keygen failed: #{err}" unless status.success?
  end

  def public_key
    File.read(public_key_path).strip if File.exist?(public_key_path)
  end

  # The SHA256 fingerprint, in the form GitHub lists next to deploy keys.
  def fingerprint
    return nil unless File.exist?(public_key_path)

    out, _err, status = Open3.capture3("ssh-keygen", "-l", "-f", public_key_path, stdin_data: "")
    out.split.second if status.success?
  end

  # git runs core.sshCommand through a shell, so every path is escaped.
  # accept-new trusts a host's key the first time we see it and refuses a
  # changed key afterwards; known_hosts lives with our keys rather than in the
  # user's ~/.ssh. Connecting to a remote can run inside a web request, so
  # BatchMode makes ssh fail instead of prompting for a passphrase or
  # password, and ConnectTimeout bounds how long an unresponsive host can
  # hold the request.
  def ssh_command
    [
      Rails.application.config.x.ssh_binary.shellescape,
      "-i #{key_path.shellescape}",
      "-o IdentitiesOnly=yes",
      "-o StrictHostKeyChecking=accept-new",
      "-o UserKnownHostsFile=#{known_hosts_path.shellescape}",
      "-o BatchMode=yes",
      "-o ConnectTimeout=10",
    ].join(" ")
  end
end
