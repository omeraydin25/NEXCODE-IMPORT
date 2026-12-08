# frozen_string_literal: true

module API
  module Entities
    class SystemHook < Hook
      expose :log_successful_deliveries,
        documentation: {
          type: 'Boolean', example: true,
          desc: 'Whether successful deliveries are recorded in recent events. ' \
            '[Introduced](https://gitlab.com/gitlab-org/gitlab/-/work_items/643569) in GitLab 19.7.'
        }
      expose :log_failed_deliveries,
        documentation: {
          type: 'Boolean', example: true,
          desc: 'Whether failed deliveries are recorded in recent events. ' \
            '[Introduced](https://gitlab.com/gitlab-org/gitlab/-/work_items/643569) in GitLab 19.7.'
        }
    end
  end
end
