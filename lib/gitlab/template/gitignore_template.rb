# frozen_string_literal: true

module Gitlab
  module Template
    class GitignoreTemplate < BaseTemplate
      class << self
        def extension
          '.gitignore'
        end

        def categories
          {
            "Languages" => '',
            "Global" => 'Global'
          }
        end

        def base_dir
          Rails.root.join('vendor/gitignore')
        end

        def finder(project = nil)
          Gitlab::Template::Finders::GlobalTemplateFinder.new(base_dir, extension, categories)
        end
      end
    end
  end
end
