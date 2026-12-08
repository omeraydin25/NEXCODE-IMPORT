# frozen_string_literal: true

module Gitlab
  module Template
    class CustomTemplate < BaseTemplate
      class << self
        def categories
          { 'Custom' => '' }
        end

        def finder(project)
          Gitlab::Template::Finders::RepoTemplateFinder.new(project, base_dir, extension, categories)
        end
      end
    end
  end
end
