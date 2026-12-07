require 'test_helper'

class NotebookSetupTest < ActionDispatch::IntegrationTest
  test "a fresh install leads to a form that creates a notebook and its repository" do
    # notebooks can't be created in static mode
    if Arquivo.static?
      return
    end

    enable_local_sync do
      get "/"
      follow_redirect! while response.redirect?
      assert_response :success
      assert_select "h1", "Hey, stranger!"
      assert_select "form[action=?] input[name=?]", notebooks_path, "notebook[name]"

      post notebooks_path, params: { notebook: { name: "work" } }

      notebook = Notebook.find_by(name: "work")
      assert notebook
      assert_redirected_to settings_path(notebook)
      assert File.directory?(File.join(notebook.to_folder_path, ".git"))

      follow_redirect!
      assert_select ".flash", /work/
    end
  end

  test "names that are unsafe or taken are refused without touching the data folder" do
    if Arquivo.static?
      return
    end

    enable_local_sync do |tmpdir|
      Notebook.create!(name: "work")
      # The whole temporary folder, not just the notebooks folder: a name like
      # "../evil" would land next to it.
      files_before = Dir.glob("**/*", File::FNM_DOTMATCH, base: tmpdir).sort

      {
        "has.dot" => "is invalid",
        "../evil" => "is invalid",
        "a/b" => "is invalid",
        "_" => "is invalid",
        "" => "can't be blank",
        "work" => "has already been taken",
        "Work" => "has already been taken",
      }.each do |name, message|
        assert_no_difference "Notebook.count", "#{name.inspect} should not create a notebook" do
          post notebooks_path, params: { notebook: { name: name } }
        end
        assert_response :unprocessable_entity
        assert_select "form[action=?] input[name=?]", notebooks_path, "notebook[name]"
        assert_select "#error_explanation", /Name #{Regexp.escape(message)}/
        assert_equal files_before, Dir.glob("**/*", File::FNM_DOTMATCH, base: tmpdir).sort
      end
    end
  end

  test "creating a notebook sets only its name" do
    if Arquivo.static?
      return
    end

    post notebooks_path, params: { notebook: { name: "work", remote: "ssh://example.com/notes.git", private_key: "SECRET-MARKER" } }

    notebook = Notebook.find_by!(name: "work")
    assert_nil notebook.remote
    assert_nil notebook.private_key
  end

  test "with notebooks, the create form appears in the usual page chrome" do
    if Arquivo.static?
      return
    end

    notebook = Notebook.create!(name: "work")

    get new_notebook_path
    assert_response :success
    assert_select "form[action=?] input[name=?]", notebooks_path, "notebook[name]"
    assert_select ".sidebar-container a[href=?]", timeline_path(notebook)
  end

  test "the notebook switcher links to the create form" do
    if Arquivo.static?
      return
    end

    notebook = Notebook.create!(name: "work")

    get timeline_path(notebook)
    assert_response :success
    assert_select ".sidebar-container a[href=?]", new_notebook_path, text: /New notebook/
  end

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
