require 'test_helper'

class NotebookSetupTest < ActionDispatch::IntegrationTest
  test "the settings page shows the key's public half and fingerprint, never the private key" do
    # no notebook settings in static mode
    if Arquivo.static?
      return
    end

    enable_local_sync do
      notebook = Notebook.create!(name: "test")
      identity = notebook.identity

      get settings_path(notebook)
      assert_response :success

      File.readlines(identity.key_path).map(&:strip).reject(&:empty?).each do |line|
        refute_includes response.body, line
      end
      assert_select "[name=?]", "notebook[private_key]", count: 0
      assert_includes response.body, identity.fingerprint
      assert_includes response.body, identity.public_key
    end
  end

  test "the settings page says when a notebook has no key yet" do
    if Arquivo.static?
      return
    end

    notebook = Notebook.create!(name: "test")

    get settings_path(notebook)
    assert_response :success

    assert_includes response.body, "no SSH key yet"
  end

  test "the settings form changes only the notebook's remote" do
    if Arquivo.static?
      return
    end

    enable_local_sync do
      notebook = Notebook.create!(name: "test")

      patch notebook_path(notebook), params: { notebook: { name: "renamed", remote: "ssh://example.com/notes.git" } }
      assert_redirected_to settings_path(notebook)

      notebook.reload
      assert_equal "test", notebook.name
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
