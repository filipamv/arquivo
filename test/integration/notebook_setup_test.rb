require 'test_helper'

class NotebookSetupTest < ActionDispatch::IntegrationTest
  test "the settings page never shows the stored private key, only its public half" do
    # no notebook settings in static mode
    if Arquivo.static?
      return
    end

    private_key = GitIdentity.generate_private_key("arquivo-test")
    notebook = Notebook.create!(name: "test", private_key: private_key)
    identity = notebook.identity
    assert identity.public_key
    assert identity.fingerprint

    get settings_path(notebook)
    assert_response :success

    private_key.lines.map(&:strip).reject(&:empty?).each do |line|
      refute_includes response.body, line
    end
    assert_includes response.body, identity.fingerprint
    assert_includes response.body, identity.public_key
  end

  test "the settings page still renders when the stored key is unreadable" do
    if Arquivo.static?
      return
    end

    notebook = Notebook.create!(name: "test", private_key: "SECRET-MARKER")

    get settings_path(notebook)
    assert_response :success

    refute_includes response.body, "SECRET-MARKER"
    assert_includes response.body, "unreadable"
  end

  test "the settings form changes only the notebook's remote" do
    if Arquivo.static?
      return
    end

    enable_local_sync do
      notebook = Notebook.create!(name: "test")

      patch notebook_path(notebook), params: { notebook: { name: "renamed", remote: "ssh://example.com/notes.git",
                                                           private_key: "SECRET-MARKER" } }
      assert_redirected_to settings_path(notebook)

      notebook.reload
      assert_equal "test", notebook.name
      assert_nil notebook.private_key
      assert_equal "ssh://example.com/notes.git", notebook.remote
    end
  end

  test "the colour form saves the colour and says so" do
    if Arquivo.static?
      return
    end

    notebook = Notebook.create!(name: "test")

    put update_notebook_path(owner: notebook.owner, notebook: notebook), params: { colours: { red: "on" } }
    assert_redirected_to settings_path(notebook)
    assert_equal "#d80303", notebook.reload.colour

    follow_redirect!
    assert_select ".flash", "Settings saved."
  end
end
