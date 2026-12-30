Rails.application.routes.draw do

  resources :notebooks
  # lambda used exclusively to handle ActiveStorage urls
  scope ':owner', constraints: lambda { |req| req.path.index("/_/") != 0 } do
    scope ':notebook' do
      get '/', to: "timeline#index", as: :timeline
      get '/page/:page', to: "timeline#index"
      get '/atom.xml', to: "timeline#feed", as: :timeline_feed
      get '/archive', to: "timeline#archive", as: :archive
      get '/archive/page/:page', to: "timeline#archive"
      get '/tags', to: "timeline#tags", as: :tags
      get '/tags/:query', to: "timeline#tag", as: :tag
      get '/tags/:query/atom.xml', to: "timeline#tag_feed", as: :tag_feed
      get '/contacts', to: "timeline#contacts", as: :contacts
      get '/contacts/:query', to: "timeline#contact", as: :contact
      get '/contacts/:query/atom.xml', to: "timeline#contact_feed", as: :contact_feed
      # Lists hidden entries, which nothing else links to, so that a site's
      # export finds them.
      get '/hidden_entries', to: "timeline#hidden_entries", as: :hidden_entries
      get '/hidden_entries/:page', to: "timeline#hidden_entries"
      get '/agenda', to: "timeline#agenda", as: :agenda
      get '/timeline/search', to: "timeline#search", as: :search
      post '/timeline/save_search', to: "timeline#save_search", as: :save_search
      delete '/timeline/save_search/:id', to: "timeline#delete_saved_search", as: :delete_saved_search

      get '/review', to: "timeline#review", as: :review
      get '/calendar', to: "calendar#monthly", as: :calendar
      get '/calendar/weekly', to: "calendar#weekly", as: :calendar_weekly
      get '/calendar/daily/(:date)', to: "calendar#daily", as: :calendar_daily

      get "/settings", to: "settings#index", as: :settings
      post "/settings/add_calendar", to: "settings#add_calendar", as: :add_calendar
      post "/settings/generate_key", to: "notebooks#generate_key", as: :generate_notebook_key
      post "/settings/connect", to: "notebooks#connect", as: :connect_notebook

      post "/", to: "entries#create", as: :create_entry
      get "/", to: redirect("/%{notebook}/timeline")
      get '/entries', to: "entries#index"
      get '/save_bookmark', to: "entries#save_bookmark", as: :save_bookmark
      post "/create_or_update", to: "entries#create_or_update", as: :create_or_update_entry
      patch "/create_or_update", to: "entries#create_or_update"

      get "_tags/:query", to: "notebooks#tags"
      get "_tags/", to: "notebooks#tags"
      get "_subjects/", to: "notebooks#subjects"
      get "_subjects/:query", to: "notebooks#subjects"
      get "_emoji/", to: "notebooks#emoji"
      get "_emoji/:query", to: "notebooks#emoji"
      get "_contacts/:query", to: "notebooks#contacts"
      get "_contacts/", to: "notebooks#contacts"

      put "/update", to: "notebooks#update", as: :update_notebook

      # begin weird entry url fuckery
      # in order to support slashes as valid parts of the url, and not have
      # the url get escaped by the url helper, you have to specify the url as
      # a glob match, i.e. /*param. but when using the `resources` keyword, you
      # cannot specify glob matches, and therefore you also cannot have nice
      # things like "resources do member do get 'foo'"
      #
      # cf https://github.com/rails/rails/issues/14636
      #
      # therefore, we have to do everything by hand, as follows:

      # resources :entries, path: "/" do
      #   member do
            # get "thread", to: "entries#show", defaults: { thread: true }, as: :threaded
            # post "copy/:target_notebook", to: "entries#copy", as: :copy
            # get "files/:filename", to: "entries#files", as: :files, constraints: { filename: /[^\/]+/ }
            # post "direct_upload", to: "active_storage/direct_uploads#create", as: :direct_upload
            get "/*id/thread", to: "entries#show", defaults: { thread: true }, as: :threaded_entry
            post "/*id/copy/:target_notebook", to: "entries#copy", as: :copy_entry
            get "/*id/files/:filename", to: "entries#files", as: :files_entry, constraints: { filename: /[^\/]+/ }
            post "/*id/direct_upload", to: "active_storage/direct_uploads#create", as: :direct_upload_entry
      #  end
      #  # normal resources stuff but with glob matches:
      get    "/new",      to: "entries#new",  as: :new_entry
      get    "/*id/edit", to: "entries#edit", as: :edit_entry
      get    "/*id",      to: "entries#show", as: :entry
      post   "/",         to: "entries#create"
      patch  "/*id",      to: "entries#update"
      put    "/*id",      to: "entries#update"
      delete "/*id",      to: "entries#destroy"
      # end weird entry url fuckery
    end
  end

  root to: "timeline#redirect_to_notebook"
  get ":owner", to: "timeline#redirect_to_notebook"

  # For details on the DSL available within this file, see https://guides.rubyonrails.org/routing.html
end
