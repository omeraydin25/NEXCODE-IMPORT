# frozen_string_literal: true

module API
  module Entities
    module Admin
      class ModelLink < Grape::Entity
        expose :type, documentation: {
          type: 'String', example: 'view_model',
          desc: 'Type of the link. Possible values: `view_model` (page of the resource that owns the record), ' \
            '`model_docs` (documentation of the record\'s feature), or `troubleshooting` (Geo troubleshooting ' \
            'documentation). The `troubleshooting` link is present only when Geo is enabled.'
        }
        expose :text, documentation: {
          type: 'String', example: 'View project', desc: 'Text to display for the link.'
        }
        expose :link, documentation: {
          type: 'String', example: 'https://gitlab.example.com/admin/projects/gitlab-org/gitlab',
          desc: 'URL of the link.'
        }
      end
    end
  end
end
