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

  test "the create form turns a name into a safe address inside the notebooks folder" do
    if Arquivo.static?
      return
    end

    enable_local_sync do
      {
        "My Notes!" => "my-notes",
        "../evil" => "evil",
        "has.dot" => "has-dot",
      }.each do |submitted, name|
        post notebooks_path, params: { notebook: { name: submitted } }

        notebook = Notebook.find_by(name: name)
        assert notebook, "#{submitted.inspect} should create a notebook called #{name.inspect}"
        assert_redirected_to settings_path(notebook)
      end

      arquivo_path = Setting.get(:arquivo, :arquivo_path)
      assert_equal ["evil", "has-dot", "my-notes"], Dir.children(File.join(arquivo_path, "notebooks")).sort
      refute File.exist?(File.join(arquivo_path, "evil"))
    end
  end

  test "names that are still invalid or taken are refused without touching the data folder" do
    if Arquivo.static?
      return
    end

    enable_local_sync do |tmpdir|
      Notebook.create!(name: "work")
      files_before = Dir.glob("**/*", File::FNM_DOTMATCH, base: tmpdir).sort

      {
        "_" => "is invalid",
        "" => "can't be blank",
        "!!!" => "can't be blank",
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

  test "with notebooks, the create form isn't a welcome page" do
    if Arquivo.static?
      return
    end

    Notebook.create!(name: "work")

    get new_notebook_path
    assert_response :success
    assert_select "h1", "New notebook"
    assert_select "h1", { text: "Hey, stranger!", count: 0 }
  end

  test "d. a notebook without a key can generate one, and replacing it asks first" do
    if Arquivo.static?
      return
    end

    enable_local_sync do
      # Notebooks created before keys were generated on creation have none.
      notebook = Notebook.create!(name: "work", skip_local_sync: true)
      notebook.skip_local_sync = false
      notebook.initialize_git
      identity = notebook.identity
      generate_path = generate_notebook_key_path(owner: notebook.owner, notebook: notebook)

      get settings_path(notebook)
      assert_select "form[action=?] [type=submit]:not([data-confirm])", generate_path, text: "Generate key"

      post generate_path
      assert_redirected_to settings_path(notebook)

      assert_match(/\Assh-ed25519 \S+ arquivo-work\z/, identity.public_key)
      assert_equal identity.ssh_command, Git.open(notebook.to_folder_path).config("core.sshCommand")

      follow_redirect!
      assert_includes response.body, identity.public_key
      # The current key may already be registered as a deploy key, so
      # replacing it asks first.
      assert_select "form[action=?] [type=submit][data-confirm]", generate_path, text: /Replace/

      first_public_key = identity.public_key
      post generate_path
      refute_equal first_public_key, identity.public_key
    end
  end

  test "the settings page's git section offers its controls" do
    if Arquivo.static?
      return
    end

    notebook = Notebook.create!(name: "work")

    get settings_path(notebook)

    assert_select "input[name=?]", "notebook[remote]"
    assert_select ".content-container details summary", "Use my own key"
    assert_select ".content-container details textarea[name=?]", "notebook[private_key]"
    assert_select "form[action=?] [type=submit]", connect_notebook_path(owner: notebook.owner, notebook: notebook),
                  text: "Connect & sync"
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

  test "the settings form refuses an HTTPS remote and says why" do
    if Arquivo.static?
      return
    end

    notebook = Notebook.create!(name: "test")

    patch notebook_path(notebook), params: { notebook: { remote: "https://github.com/you/notes.git" } }
    assert_redirected_to settings_path(notebook)
    assert_nil notebook.reload.remote

    follow_redirect!
    assert_select ".flash.flash-error", /SSH address/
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
