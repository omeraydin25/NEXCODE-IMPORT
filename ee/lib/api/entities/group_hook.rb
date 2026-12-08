# frozen_string_literal: true

module API
  module Entities
    class GroupHook < ::API::Entities::Hook
      expose :group_id, documentation: { type: 'Integer', format: 'int64', example: 1 }
      expose :issues_events, documentation: { type: 'Boolean' }
      expose :confidential_issues_events, documentation: { type: 'Boolean' }
      expose :note_events, documentation: { type: 'Boolean' }
      expose :confidential_note_events, documentation: { type: 'Boolean' }
      expose :pipeline_events, documentation: { type: 'Boolean' }
      expose :wiki_page_events, documentation: { type: 'Boolean' }
      expose :job_events, documentation: { type: 'Boolean' }
      expose :deployment_events, documentation: { type: 'Boolean' }
      expose :feature_flag_events, documentation: { type: 'Boolean' }
      expose :releases_events, documentation: { type: 'Boolean' }
      expose :milestone_events, documentation: { type: 'Boolean' }
      expose :subgroup_events, documentation: { type: 'Boolean' }
      expose :emoji_events, documentation: { type: 'Boolean' }
      expose :resource_access_token_events, documentation: { type: 'Boolean' }
      expose :member_events, documentation: { type: 'Boolean' }
      expose :vulnerability_events, documentation: { type: 'Boolean' }
      expose :project_events, documentation: { type: 'Boolean' }
      expose :duo_flow_callback_enabled, documentation: { type: 'Boolean' }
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
