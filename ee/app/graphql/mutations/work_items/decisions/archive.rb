# frozen_string_literal: true

module Mutations
  module WorkItems
    module Decisions
      class Archive < BaseMutation
        graphql_name 'WorkItemDecisionArchive'

        description 'Archives a resolved decision in the decision log of a work item. ' \
          'The decision is kept but marked as archived. Open decisions cannot be archived, ' \
          'and archiving cannot be undone.'

        authorize :update_work_item_decision
        authorize_granular_token permissions: :update_work_item_decision,
          boundaries: [
            { boundary_argument: :id, boundary: :resource_parent, boundary_type: :project },
            { boundary_argument: :id, boundary: :resource_parent, boundary_type: :group }
          ]

        argument :id,
          ::Types::GlobalIDType[::WorkItems::Decision],
          required: true,
          description: 'Global ID of the decision.'

        field :decision, ::Types::WorkItems::DecisionType,
          null: true,
          description: 'Decision after mutation.'

        def resolve(id:)
          decision = ::Gitlab::Graphql::Lazy.force(GitlabSchema.find_by_gid(id))
          raise_resource_not_available_error! unless decision

          authorize!(decision.work_item)

          # get_widget covers type registration, ai_workflows licensing, and
          # the decision_log feature flag
          raise_resource_not_available_error! unless decision.work_item.get_widget(:decision_log)

          response = ::WorkItems::Decisions::ArchiveService.new(
            decision: decision,
            current_user: current_user
          ).execute
          raise_resource_not_available_error! if response.reason == :not_found

          {
            decision: decision,
            errors: response.errors
          }
        end
      end
    end
  end
end
