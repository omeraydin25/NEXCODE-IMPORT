# frozen_string_literal: true

module EE
  module API
    module ProjectMilestones
      extend ActiveSupport::Concern

      prepended do
        include EE::API::MilestoneResponses # rubocop: disable Cop/InjectEnterpriseEditionModule

        params do
          requires :id, types: [String, Integer], desc: 'ID or URL-encoded path of the project.'
        end
        resource :projects, requirements: ::API::NAMESPACE_OR_PROJECT_REQUIREMENTS do
          desc 'List all burndown chart events for a milestone' do
            detail 'Lists all burndown chart events for a specified milestone.'
            success ::API::Entities::BurndownEvent
            is_array true
            failure [
              { code: 401, message: 'Unauthorized' },
              { code: 403, message: 'Forbidden' },
              { code: 404, message: 'Not found' },
              { code: 405, message: 'Method not allowed' }
            ]
            tags ['milestones']
          end
          route_setting :tier, :premium
          route_setting :authorization, permissions: :read_milestone_burndown_event, boundary_type: :project
          get ':id/milestones/:milestone_id/burndown_events' do
            authorize! :read_milestone, user_project

            milestone_burndown_events_for(user_project)
          end
        end
      end
    end
  end
end
