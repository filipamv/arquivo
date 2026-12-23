require 'test_helper'

require File.join(Rails.root, "db/migrate/20261222150000_drop_private_key_from_notebooks")

# Running the migration itself would drop the column from the test database,
# so these tests call the step that moves each stored key onto disk.
class DropPrivateKeyFromNotebooksTest < ActiveSupport::TestCase
  test "writes a stored key that isn't on disk, with its public half" do
    Dir.mktmpdir do |dir|
      oracle_path = File.join(dir, "oracle")
      system("ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-C", "oracle", "-f", oracle_path, exception: true)
      # The old settings form stored keys as pasted into a textarea, with CRLF line endings.
      stored_key = File.read(oracle_path).gsub("\n", "\r\n")
      identities_path = File.join(dir, ".identities")

      DropPrivateKeyFromNotebooks.new.ensure_key_files(identities_path, 7, stored_key)

      key_path = File.join(identities_path, "notebook-7.key")
      assert_equal File.read(oracle_path), File.read(key_path)
      assert_equal 0600, File.stat(key_path).mode & 0777
      assert_equal File.read("#{oracle_path}.pub").split.take(2), File.read("#{key_path}.pub").split.take(2)
    end
  end

  test "keeps key files already on disk, making the private key readable only by its owner" do
    Dir.mktmpdir do |dir|
      identities_path = File.join(dir, ".identities")
      key_path = File.join(identities_path, "notebook-7.key")
      FileUtils.mkdir_p(identities_path)
      system("ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-C", "on-disk", "-f", key_path, exception: true)
      File.chmod(0644, key_path)
      files_before = [File.read(key_path), File.read("#{key_path}.pub")]

      DropPrivateKeyFromNotebooks.new.ensure_key_files(identities_path, 7, "a different stored key")

      assert_equal files_before, [File.read(key_path), File.read("#{key_path}.pub")]
      assert_equal 0600, File.stat(key_path).mode & 0777
    end
  end
end
