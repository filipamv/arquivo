class Notebook < ApplicationRecord
  has_many :calendar_imports, foreign_key: :notebook, primary_key: :name
  has_many :entries, foreign_key: :notebook, primary_key: :name
  has_many :links
  has_many :tags, foreign_key: :notebook, primary_key: :name
  has_many :contacts, foreign_key: :notebook, primary_key: :name
  has_many :saved_searches, foreign_key: :notebook, primary_key: :name

  has_many :sync_states, dependent: :delete_all

  # macOS and Windows folders are case-insensitive: "Work" and "work" would share one repository.
  validates :name, presence: true,
                   uniqueness: { case_sensitive: false },
                   format: { with: /\A[a-z0-9][a-z0-9_-]*\z/i }

  # Arquivo reaches remotes with the notebook's SSH key (see GitIdentity) and
  # has no way to sign in over HTTP(S): git would ask for a username and
  # password that nobody is there to type. Only checked when the remote
  # changes, so notebooks saved with one before this check still save.
  HTTP_REMOTE = %r{\Ahttps?://}i
  validate :remote_is_not_http, if: :will_save_change_to_remote?

  after_create :initialize_git, :generate_identity
  attr_accessor :skip_local_sync

  def self.for(name)
    self.find_by(name: name)
  end

  def self.default
    "journal"
  end

  # PushToGitJob and PullAllFromGit call these in the background, where no one
  # can be told about a failure, so they log it instead of raising; that also
  # keeps one failing notebook from stopping the job for the others.
  def push_to_git!
    SyncWithGit.new(self).push! if syncs_with_git?
  rescue SyncWithGit::Error => e
    Arquivo.logger.error "Pushing the #{name} notebook failed: #{e.message}"
  end

  def pull_from_git!
    SyncWithGit.new(self).pull! if syncs_with_git?
  rescue SyncWithGit::Error => e
    Arquivo.logger.error "Pulling the #{name} notebook failed: #{e.message}"
  end

  def sync_git_settings!
    SyncWithGit.new(self).setup_git_remote_and_key! if syncs_with_git?
  end

  # A notebook imported from a folder of files, such as a website's source,
  # is read from that folder: the folder is the source of truth, not a
  # repository of YAML files that Arquivo commits to. Its to_folder_path is
  # the imported folder, so writing YAML there would litter the site's source.
  def imported_from_folder?
    import_path.present?
  end

  def syncs_with_git?
    !(Arquivo.static? || imported_from_folder?)
  end

  def identity(arquivo_path = nil)
    GitIdentity.new(self, arquivo_path)
  end

  def http_remote?
    remote.to_s.match?(HTTP_REMOTE)
  end

  def to_s
    name
  end

  def to_param
    name
  end

  def name_with_owner
    "#{owner}/#{self}"
  end

  def cast_twz_to_time(hash)
    hash.reduce({}) do |h, (k,v)|
      if v.is_a?(ActiveSupport::TimeWithZone)
        h[k] = v.to_time
      else
        h[k] = v
      end

      h
    end
  end

  # The remote is this install's setting, not part of the notebook's files.
  def export_attributes
    self.attributes.except("id", "remote")
  end

  def to_yaml
    cast_twz_to_time(export_attributes).to_yaml
  end

  def to_folder_path(path = nil)
    # if we do not supply a path, first check to see if we stored a a notebook
    # path on import. If we did not, then let's go ahead and use the system
    # default arquivo path
    if self.import_path
      return import_path
    else
      path ||= Setting.get(:arquivo, :arquivo_path)

      File.join(path, "notebooks", self.to_s)
    end
  end

  def to_full_file_path(path = nil)
    path ||= Setting.get(:arquivo, :arquivo_path)
    File.join(to_folder_path(path), "notebook.yaml")
  end

  def initialize_git
    if syncs_to_disk?
      SyncToDisk.new(self).write_notebook_file
      syncer = SyncWithGit.new(self)
      syncer.init!
    end
  end

  def owner
    @owner ||= User.current
  end

  def title
    @title ||= self.entries.find_by(identifier: "_title")
  end

  def description
    @description ||= self.entries.find_by(identifier: "_description")
  end

  def settings
    @settings ||= NotebookSettings.new(self)
  end

  private

  def remote_is_not_http
    if http_remote?
      errors.add(:remote, :http_remote,
                 message: "must be an SSH address, such as git@github.com:you/notes.git. " \
                          "Arquivo connects with the notebook's SSH key and can't sign in over HTTPS")
    end
  end

  def syncs_to_disk?
    !(skip_local_sync || Rails.application.config.skip_local_sync) && syncs_with_git?
  end

  # Notebooks created before keys were generated here get theirs from the
  # settings page instead.
  def generate_identity
    if syncs_to_disk?
      identity.generate!
      sync_git_settings!
    end
  end
end
