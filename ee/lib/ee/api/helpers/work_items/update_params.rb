# frozen_string_literal: true

module EE
  module API
    module Helpers
      module WorkItems
        module UpdateParams
          extend ActiveSupport::Concern
          extend ::Grape::API::Helpers

          prepended do
            params :work_item_update_features_ee do
              optional :color, type: Hash, desc: 'Input for color feature. Premium and Ultimate only.' do
                requires :color, type: String,
                  desc: 'Color of the work item as a hex code (for example, "#e24329").'
              end

              optional :health_status, type: Hash, desc: 'Input for health status feature. Ultimate only.' do
                optional :health_status, type: String,
                  values: ::Issue.health_statuses.keys,
                  desc: 'Health status. Values: on_track, needs_attention, or at_risk.'
              end

              optional :iteration, type: Hash, desc: 'Input for iteration feature. Premium and Ultimate only.' do
                optional :iteration_id, type: Integer,
                  desc: 'ID of the iteration to assign to the work item. Null to unset.'
              end

              optional :weight, type: Hash, desc: 'Input for weight feature. Premium and Ultimate only.' do
                optional :weight, type: Integer,
                  desc: 'Weight of the work item. Null to unset.'
              end

              optional :progress, type: Hash, desc: 'Input for progress feature. Ultimate only.' do
                requires :current_value, type: Integer,
                  desc: 'Current progress value of the work item.'
                optional :start_value, type: Integer, desc: 'Start value of the work item.'
                optional :end_value, type: Integer, desc: 'End value of the work item.'
              end

              optional :verification_status, type: Hash,
                desc: 'Input for verification status feature. Ultimate only.' do
                requires :verification_status, type: String,
                  values: ::RequirementsManagement::TestReport.states.keys,
                  desc: 'Verification status of the work item.'
              end

              optional :status, type: Hash, desc: 'Input for status feature. Premium and Ultimate only.' do
                optional :status_id, type: Integer,
                  desc: 'ID of the status to assign to the work item. The namespace determines whether this ' \
                    'resolves to a custom status or a system-defined status, as the two are mutually exclusive ' \
                    'per namespace. Cannot be used with `name` or `state_event`.'
                optional :name, type: String, allow_blank: false,
                  desc: "Name of the status to assign to the work item. Resolved case-insensitively against " \
                    "the work item's status lifecycle. Cannot be used with `status_id` or `state_event`. " \
                    "Introduced in GitLab 19.7."
                mutually_exclusive :status_id, :name
              end

              optional :agent_plan, type: Hash, desc: 'Input for agent plan feature.' do
                optional :content, type: String,
                  desc: 'Content of the agent plan.',
                  limit: ::WorkItems::AgentPlan::CONTENT_LENGTH_MAX
                optional :readiness_score, type: Integer,
                  desc: 'Readiness score of the agent plan (0-100).'
                optional :readiness_score_feedback, type: String,
                  desc: 'Markdown feedback explaining the readiness score.',
                  limit: ::WorkItems::AgentPlan::CONTENT_LENGTH_MAX
              end

              optional :custom_fields, type: Array,
                desc: 'Input for custom fields feature. Maximum 30. Each entry takes custom_field_id and ' \
                  'the value attribute for the field type. Premium and Ultimate only.', limit: 30 do
                optional :custom_field_id, type: Integer,
                  desc: 'Numeric ID of the custom field.'
                optional :text_value, type: String,
                  desc: 'Value for custom fields with text type.'
                optional :number_value, type: Float,
                  desc: 'Value for custom fields with number type.'
                optional :date_value, type: Date,
                  desc: 'Value for custom fields with date type.'
                optional :selected_option_ids, type: Array[Integer],
                  desc: 'Numeric IDs of the selected options for custom fields with select type. Maximum 30.',
                  limit: 30
              end
            end
          end
        end
      end
    end
  end
end
