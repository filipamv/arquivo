# honestly, just a quick convenience wrapper
class NotebookSettings
  attr_reader :notebook_namespace
  FORCE_BOOL = {
    "disable_mentions" => true,
    "remove_subject" => true
  }
  def initialize(notebook)
    @notebook = notebook
    @notebook_namespace = "notebook-#{notebook}"
  end

  def get(key)
    v = Setting.get(notebook_namespace, key) || Setting::DEFAULTS.dig(:site, key)

    if FORCE_BOOL[key]
      case v
      when nil
        false
      when "f"
        false
      when "t"
        true
      end
    else
      v
    end
  end

  def set(key, value)
    Setting.set(notebook_namespace, key, value)
  end

  def all
    Setting.where(namespace: notebook_namespace)
  end

  def render_options
    self.all.where(key: ["sanitize", "smart_punctuation"]).map do |s|

      value = case s.value
              when "f"
                false
              when "t"
                true
              else
                s.value
              end

      [s.key.to_sym,value]
    end.to_h
  end

  def disable_mentions?
    get("disable_mentions")
  end

  # Whether an entry's page leaves out the entry's first heading, which it
  # shows as the subject instead. Sites' templates show the subject as the
  # page's title and the app's don't, so unless .site/config.yaml or the
  # settings say otherwise, a notebook imported from a folder leaves it out.
  def remove_subject?
    if Setting.get(notebook_namespace, "remove_subject").nil?
      @notebook.imported_from_folder?
    else
      get("remove_subject")
    end
  end
end
