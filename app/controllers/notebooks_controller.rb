class NotebooksController < ApplicationController
  skip_before_action :current_notebook, :current_nwo, :check_imports, :resync_with_remotes, only: [:new, :create, :update]

  def new
    @notebook = Notebook.new
  end

  def create
    # Here rather than in Notebook: importers must refuse a name they can't
    # use, not rename a notebook whose entries refer to it by name.
    name = params.require(:notebook).permit(:name)[:name].to_s.parameterize
    @notebook = Notebook.create(name: name)

    if @notebook.persisted?
      redirect_to settings_path(@notebook), notice: "Created the #{@notebook} notebook."
    else
      render :new, status: :unprocessable_entity
    end
  end

  def tags

    query = Tag.where(notebook: @current_notebook.name).order(updated_at: :desc).limit(8).select(:id, :name)
    if params[:query]
      query = query.where("name like ?", "%#{params[:query]}%")
    end

    render json: query
  end

  def contacts
    query = Contact.where(notebook: @current_notebook.name).order(updated_at: :desc).limit(8).select(:id, :name)
    if params[:query]
      query = query.where("name like ?", "%#{params[:query]}%")
    end

    render json: query
  end

  def subjects
    query = current_notebook.entries.order(updated_at: :desc).limit(8)

    if params[:query]
      query = query.where("subject like ?", "%#{params[:query]}%")
    else
      query = query.where("subject is not null")
    end

    # TODO TEST THIS PLEASE, including change in wiki link
    response = query.select(:identifier, :url, :subject, :kind).map do |entry|
      if entry.bookmark?
        { identifier: entry.url, subject: entry.subject }
      else
        { identifier: entry.identifier, subject: entry.subject }
      end
    end

    render json: response
  end

  # TODO: test
  def emoji
    if params[:query]
      query = Set.new

      if lookup = Emoji.find_by_alias(params[:query])
        query << lookup
      end

      query = query + Emoji.all.find_all { |e| e.name.index(params[:query]) }.take(8).to_set
    else
      query = Emoji.all.take(8)
    end

    render json: query.map { |e| {id: e.raw, name: "#{e.raw} #{e.name}"} }
  end


  def update
    # The git settings form posts to /notebooks/:id. The colour form posts to
    # /:owner/:notebook/update, where params[:notebook] is the notebook's name.
    @notebook = current_user.notebooks.find_by!(name: params[:id] || params[:notebook])

    if params[:colours]
      colour = nil;
      case params[:colours]
      when { "blue" => "on" }
        colour = "#0366d6"
      when { "red" => "on" }
        colour = "#d80303"
      when { "purple" => "on" }
        colour = "purple"
      end

      if colour
        @notebook.colour = colour
      end
    end

    if @notebook.update(notebook_params)
      if @notebook.saved_change_to_remote?
        @notebook.initialize_git
        @notebook.sync_git_settings!
      end

      redirect_to settings_path(@notebook), notice: "Settings saved."
    else
      # TODO: flash, render the page, whatever. for now we swallow errors cos
      # i don't have time to wrap this up.
      redirect_to settings_path(@notebook)
    end
  end

  # Arquivo generates the key so that no private key needs to be pasted into a
  # web form; only its public half is shown, to be registered on the remote.
  def generate_key
    current_notebook.update!(private_key: GitIdentity.generate_private_key("arquivo-#{current_notebook}"))
    current_notebook.sync_git_settings!
    redirect_to settings_path(current_notebook),
                notice: "Generated a new SSH key. Add its public key to your remote as a deploy key with write access."
  end

  # Runs inside the request: connecting takes seconds, and its outcome,
  # including git's errors, goes straight back to whoever pressed the button.
  def connect
    result = ConnectToRemote.new(current_notebook).call
    flash[result.success? ? :notice : :alert] = result.message
    redirect_to settings_path(current_notebook)
  end

  def notebook_params
    # The colour form sends no notebook attributes (see update).
    return {} unless params[:notebook].is_a?(ActionController::Parameters)

    params.require(:notebook).permit(:remote)
  end
end
