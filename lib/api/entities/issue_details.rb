# frozen_string_literal: true

module API
  module Entities
    class IssueDetails < Issue
      expose :lock_version,
        documentation: {
          type: 'Integer', example: 3,
          desc: 'Version of the title and description, incremented when either changes. Pass it as ' \
            '`lock_version` when updating the issue to detect concurrent title or description edits. ' \
            '[Introduced](https://gitlab.com/gitlab-org/gitlab/-/work_items/639799) in GitLab 19.7.'
        }
    end
  end
end
