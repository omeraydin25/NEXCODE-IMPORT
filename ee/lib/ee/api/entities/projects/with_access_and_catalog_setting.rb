# frozen_string_literal: true

module EE
  module API
    module Entities
      module Projects
        module WithAccessAndCatalogSetting
          extend ActiveSupport::Concern

          prepended do
            # Exposed on the single-project endpoint only: reading the cascading setting
            # queries the project's locked ancestors, which would add N+1 queries to `GET /projects`.
            expose :ai_governance_enabled,
              documentation: {
                type: 'Boolean',
                desc: 'If `true`, AI Governance is turned on for the project. ' \
                  'Returned only for users with the Developer, Maintainer, or Owner role, and for auditor users. ' \
                  'Returned only when getting a single project. ' \
                  '[Introduced](https://gitlab.com/gitlab-org/gitlab/-/merge_requests/275185) in GitLab 19.7.'
              },
              if: ->(project, options) {
                Ability.allowed?(options[:current_user], :read_ai_agent_governance, project)
              } do |project|
              ::Ai::Governance::AgentGovernance.enabled_for?(project)
            end
          end
        end
      end
    end
  end
end
