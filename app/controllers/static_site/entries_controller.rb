module StaticSite
  class EntriesController < StaticSiteController
    include ServesEntries

    before_action :set_entry, only: [:show, :edit, :update, :destroy, :files, :copy]

    # GET /entries/1
    # GET /entries/1.json
    def show
      if @entry.document?
        blob = @entry.files.blobs.first
        serve_blob(blob)

      elsif @entry.manifest?
        render plain: @entry.body, content_type: 'text/css'

      elsif @entry.note? || @entry.bookmark? || @entry.template?
        @show_thread = params[:thread].present?
        @renderer = EntryRenderer.new(@entry, remove_subject: true)
        @current_date = @entry.occurred_at.strftime("%Y-%m-%d")

      else
        render plain: "", status: 404
      end
    end

    def files
      blob = @entry.files.blobs.find_by!(filename: params[:filename])
      serve_blob(blob)
    end

    # drop `static_site/` prefix, see StaticSiteController#prepend_custom_paths
    def self.controller_path
      "entries"
    end

    private
    def set_entry
      @entry = find_entry_by_path || raise(ActiveRecord::RecordNotFound)
    end
  end
end
