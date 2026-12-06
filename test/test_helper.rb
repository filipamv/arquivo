ENV['RAILS_ENV'] ||= 'test'
require_relative '../config/environment'
require 'rails/test_help'

class ActiveSupport::TestCase
  include FactoryBot::Syntax::Methods
  include UrlHelper

  # Run tests in parallel with specified workers
  parallelize(workers: :number_of_processors)

  # Setup all fixtures in test/fixtures/*.yml for all tests in alphabetical order.
  fixtures :all

  # /dev/null to ensure we don't accidentally clobber ~/Documents/arquivo
  DEV_NULL_ARQUIVO_PATH = "/dev/null/arquivo"
  Setting::DEFAULTS[:arquivo][:arquivo_path] = DEV_NULL_ARQUIVO_PATH

  # tests that use local sync must enable it specifically
  Rails.application.config.skip_local_sync = true

  def enable_local_sync(&block)
    Rails.application.config.skip_local_sync = false
    begin
      Dir.mktmpdir do |tmpdir|
        Setting::DEFAULTS[:arquivo][:arquivo_path] = File.join(tmpdir, "arquivo")
        yield tmpdir
      end
    ensure
      Setting::DEFAULTS[:arquivo][:arquivo_path] = DEV_NULL_ARQUIVO_PATH
      Rails.application.config.skip_local_sync = true
    end
  end

  # Replaces ssh with test/support/fake_ssh for the duration of the block, so
  # that a remote like ssh://fakehost/<path to a local bare repo> works without
  # a network. Apply the notebook's git settings (sync_git_settings!) inside
  # the block: that is when the ssh program is written into the repository's
  # core.sshCommand. Yields the path of the log the fake appends its arguments
  # to; read it with fake_ssh_invocations.
  def with_fake_ssh
    Dir.mktmpdir do |dir|
      log_path = File.join(dir, "fake_ssh.log")
      previous_ssh_binary = Rails.application.config.x.ssh_binary
      begin
        Rails.application.config.x.ssh_binary = Rails.root.join("test/support/fake_ssh").to_s
        ENV["FAKE_SSH_LOG"] = log_path
        yield log_path
      ensure
        Rails.application.config.x.ssh_binary = previous_ssh_binary
        ENV.delete("FAKE_SSH_LOG")
      end
    end
  end

  # Each invocation is the argument list ssh received, e.g.
  # ["-i", "/path/key", ..., "fakehost", "git-upload-pack '/path/repo.git'"].
  def fake_ssh_invocations(log_path)
    return [] unless File.exist?(log_path)

    File.readlines(log_path).map { |line| JSON.parse(line) }
  end
end
