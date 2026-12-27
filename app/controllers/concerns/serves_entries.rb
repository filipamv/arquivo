# Finds the entry an entry route names and serves its files, for both the
# app's and the static site's controllers.
module ServesEntries
  private

  # Rails reads a path's last extension as its format, so /2021/post.html
  # arrives as id "2021/post" with format "html". Links to pages end in .html
  # (see UrlHelper), while a document entry's identifier keeps its own
  # extension, like "cv.pdf"; so the identifier with the format joined back
  # on is tried first, then the identifier alone.
  def entry_identifier_candidates
    if params[:format]
      ["#{params[:id]}.#{params[:format]}", params[:id]]
    else
      [params[:id]]
    end
  end

  def find_entry_by_path
    candidates = entry_identifier_candidates
    found = current_notebook.entries.where(identifier: candidates).index_by(&:identifier)
    candidates.lazy.map { |identifier| found[identifier] }.find(&:itself)
  end

  # Serves the file's bytes at the requested path, rather than redirecting to
  # ActiveStorage's URL, so that a site's export saves the file where the
  # page links to it.
  def serve_blob(blob)
    path = blob.service.path_for(blob.key)
    content_type = blob.content_type
    disposition = params[:disposition]

    # Taken from ActiveStorage::DiskController#serve_file @ 6.0.2.1
    Rack::File.new(nil).serving(request, path).tap do |(status, headers, body)|
      self.status = status
      self.response_body = body

      headers.each do |name, value|
        response.headers[name] = value
      end

      response.headers["Content-Type"] = content_type || ActiveStorage::BaseController::DEFAULT_SEND_FILE_TYPE
      response.headers["Content-Disposition"] = disposition || ActiveStorage::BaseController::DEFAULT_SEND_FILE_DISPOSITION
    end
  end
end
