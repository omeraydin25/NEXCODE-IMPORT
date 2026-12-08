# frozen_string_literal: true

module API
  module Entities
    class IssueLink < Grape::Entity
      expose :id,
        documentation: {
          type: 'Integer', format: 'int64', example: 1,
          desc: 'ID of the issue link. ' \
            '[Introduced](https://gitlab.com/gitlab-org/gitlab/-/work_items/585093) in GitLab 18.9.'
        }
      expose :source, as: :source_issue, using: ::API::Entities::IssueBasic,
        documentation: { type: '::API::Entities::IssueBasic', desc: 'Source issue of the relationship.' }
      expose :target, as: :target_issue, using: ::API::Entities::IssueBasic,
        documentation: { type: '::API::Entities::IssueBasic', desc: 'Target issue of the relationship.' }
      expose :link_type,
        documentation: {
          type: 'String', example: 'relates_to',
          desc: 'Type of the relationship. Possible values are `relates_to`, `blocks` and `is_blocked_by`.'
        }
    end
  end
end
