require 'test_helper'

class NotebookTest < ActiveSupport::TestCase
  test "to_folder_path works as intended" do
    notebook = Notebook.create(name: "testmctest")
    assert notebook.to_folder_path.index("arquivo/notebooks/testmctest")
  end

  test "by default in test envs the filesystem path is a temp dir" do
    notebook = Notebook.create(name: "testmctest")
    assert Rails.application.config.skip_local_sync
    refute notebook.to_folder_path.index(ENV["HOME"])
    refute notebook.to_folder_path.index("Documents")
  end

  test "accepts names made of letters, digits, hyphens and underscores" do
    ["work", "test-notebook", "Journal_2020", "1"].each do |name|
      notebook = Notebook.new(name: name)
      assert notebook.valid?, "expected #{name.inspect} to be valid, got: #{notebook.errors.full_messages}"
    end
  end

  test "rejects names that are unsafe as a folder or URL segment" do
    [nil, "", " ", "../evil", "a/b", "has.dot", "_", "-work", "has space", "work\n"].each do |name|
      notebook = Notebook.new(name: name)
      refute notebook.valid?, "expected #{name.inspect} to be invalid"
      assert_includes notebook.errors.attribute_names, :name
    end
  end

  test "accepts SSH remotes, local paths, and no remote" do
    ["git@example.com:you/notes.git", "ssh://git@example.com/you/notes.git", "/srv/git/notes.git", nil, ""].each do |remote|
      notebook = Notebook.new(name: "work", remote: remote)
      assert notebook.valid?, "expected #{remote.inspect} to be valid, got: #{notebook.errors.full_messages}"
    end
  end

  test "rejects HTTP and HTTPS remotes" do
    ["https://example.com/you/notes.git", "HTTP://example.com/notes.git"].each do |remote|
      notebook = Notebook.new(name: "work", remote: remote)
      refute notebook.valid?, "expected #{remote.inspect} to be invalid"
      assert notebook.errors.of_kind?(:remote, :http_remote)
    end
  end

  test "a notebook saved with an HTTPS remote before they were refused can still be saved" do
    notebook = Notebook.create!(name: "work")
    notebook.update_column(:remote, "https://example.com/you/notes.git")

    notebook.colour = "purple"
    assert notebook.save, notebook.errors.full_messages.to_sentence
  end

  test "rejects a name that is already taken, ignoring case" do
    Notebook.create!(name: "work")

    ["work", "Work"].each do |name|
      notebook = Notebook.new(name: name)
      refute notebook.valid?, "expected #{name.inspect} to be rejected as a duplicate"
      assert notebook.errors.of_kind?(:name, :taken)
    end
  end
end
