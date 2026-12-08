# frozen_string_literal: true

module Mutations
  module ComplianceManagement
    module Standards
      class RefreshAdherenceChecks < BaseMutation
        graphql_name 'RefreshStandardsAdherenceChecks'

        include Mutations::ResolvesGroup

        authorize :read_compliance_dashboard
        authorize_granular_token permissions: :read_compliance_dashboard,
          boundary_argument: :group_path, boundary_type: :group

        argument :group_path, GraphQL::Types::ID,
          required: true,
          description: 'Group path.'

        field :adherence_checks_status, ::Types::ComplianceManagement::StandardsAdherenceChecksStatusType,
          null: true,
          description: 'Progress of standards adherence checks.'

        def resolve(group_path:)
          group = authorized_find!(group_path)

          return { errors: [::Gitlab::ApplicationRateLimiter.throttled_error_message] } if refresh_throttled?(group)

          response = ::ComplianceManagement::Standards::RefreshService
                       .new(group: group, current_user: current_user).execute

          if response.success?
            payload = response.payload.transform_keys(&:to_sym)

            adherence_checks_status = { started_at: Time.parse(payload[:started_at]),
                                        total_checks: payload[:total_checks],
                                        checks_completed: payload[:checks_completed] }

            { adherence_checks_status: adherence_checks_status, errors: [] }
          else
            { errors: response.errors }
          end
        end

        private

        def refresh_throttled?(group)
          # While a refresh is tracked, the call only returns its progress and enqueues no checks.
          return false if ::ComplianceManagement::StandardsAdherenceChecksTracker.new(group.id).already_enqueued?

          # Group rule first, so a poll before the worker runs does not use up a user slot.
          ::Gitlab::ApplicationRateLimiter.throttled?(
            :compliance_standards_adherence_refresh_per_group, scope: { group: group }
          ) || ::Gitlab::ApplicationRateLimiter.throttled?(
            :compliance_standards_adherence_refresh_per_user, scope: { user: current_user }
          )
        end

        def find_object(group_path)
          resolve_group(full_path: group_path)
        end
      end
    end
  end
end
