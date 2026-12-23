require "open3"

# Private keys now live only on disk, at
# <arquivo_path>/.identities/notebook-<id>.key next to their .pub. Saving a
# key already wrote it there, so this normally finds every file in place. It
# writes any that are missing before dropping the column, which would
# otherwise take the last copy of those keys with it.
#
# Uses SQL rather than the app's models, which will keep changing after this
# migration is written.
class DropPrivateKeyFromNotebooks < ActiveRecord::Migration[7.0]
  def up
    identities_path = File.join(arquivo_path, ".identities")
    select_rows("SELECT id, private_key FROM notebooks WHERE private_key IS NOT NULL AND private_key <> ''").each do |id, private_key|
      ensure_key_files(identities_path, Integer(id), private_key)
    end

    remove_column :notebooks, :private_key
  end

  # The keys stay on disk, where Arquivo now reads them.
  def down
    add_column :notebooks, :private_key, :text
  end

  def ensure_key_files(identities_path, id, private_key)
    key_path = File.join(identities_path, "notebook-#{id}.key")

    unless File.exist?(key_path)
      FileUtils.mkdir_p(identities_path)
      # Keys were pasted into a textarea, so they may have CRLF line endings
      # or no final newline, which ssh can't read.
      File.write(key_path, private_key.encode(universal_newline: true).chomp + "\n", perm: 0600)
    end
    File.chmod(0600, key_path)

    unless File.exist?("#{key_path}.pub")
      # -P "" fails on a passphrase-protected key instead of prompting.
      out, err, status = Open3.capture3("ssh-keygen", "-y", "-P", "", "-f", key_path, stdin_data: "")
      if status.success?
        File.write("#{key_path}.pub", out)
      else
        say "Notebook #{id}'s key at #{key_path} is unreadable (#{err.strip}); generate a new one in its settings."
      end
    end
  end

  private

  # Where Setting.get(:arquivo, :arquivo_path) pointed when this was written.
  def arquivo_path
    select_value("SELECT value FROM key_values WHERE namespace = 'arquivo' AND key = 'arquivo_path' LIMIT 1") ||
      ENV["ARQUIVO_PATH"] ||
      (File.exist?("/data") ? "/data" : File.join(ENV["HOME"], "Documents", "arquivo"))
  end
end
