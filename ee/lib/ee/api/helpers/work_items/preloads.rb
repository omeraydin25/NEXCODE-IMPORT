# frozen_string_literal: true

module EE
  module API
    module Helpers
      module WorkItems
        module Preloads
          extend ::Gitlab::Utils::Override

          # Covers both serializing the sourcing records and their read_work_item / read_milestone checks
          SOURCING_WORK_ITEM_PRELOADS = ::API::Helpers::WorkItems::Preloads::WORK_ITEM_POLICY_AND_NAMESPACE_PRELOADS
          SOURCING_MILESTONE_PRELOADS = [
            { group: :route },
            { project: [:project_feature, { namespace: :route }] }
          ].freeze

          EE_FEATURE_PRELOADS = {
            agent_plan: [:agent_plan, :assignees],
            health_status: [],
            color: [:color],
            progress: [:progress],
            iteration: [{ iteration: :group }],
            status: [{ current_status: :custom_status }],
            weight: [:weights_source],
            custom_fields: [
              :namespace,
              :text_field_values,
              :number_field_values,
              :date_field_values,
              { select_field_values: :custom_field_select_option }
            ],
            start_and_due_date: [
              {
                dates_source: {
                  start_date_sourcing_work_item: SOURCING_WORK_ITEM_PRELOADS,
                  due_date_sourcing_work_item: SOURCING_WORK_ITEM_PRELOADS,
                  start_date_sourcing_milestone: SOURCING_MILESTONE_PRELOADS,
                  due_date_sourcing_milestone: SOURCING_MILESTONE_PRELOADS
                }
              }
            ]
          }.freeze

          override :preload_associations_for
          def preload_associations_for(field_keys, feature_keys, resource_parent)
            preloads = super

            ee_preloads = feature_keys.flat_map do |feature|
              EE_FEATURE_PRELOADS.fetch(feature, [])
            end

            (preloads + ee_preloads).uniq
          end

          override :preload_read_authorization
          def preload_read_authorization(work_items, field_keys, feature_keys, related_only: false)
            preload_dates_sourcing_projects(work_items, feature_keys)
            super
          end

          override :read_authorization_subjects
          def read_authorization_subjects(work_items, field_keys, feature_keys)
            super + dates_sourcing_work_items(work_items, feature_keys) +
              dates_sourcing_milestones(work_items, feature_keys)
          end

          override :count_preloads_for
          def count_preloads_for(work_items, field_keys, feature_keys)
            preloads = super
            preloads[:blocked_by_counts] = preload_blocked_by_counts(work_items) if feature_keys.include?(:linked_items)
            preloads
          end

          private

          # @param work_items [Array<WorkItem>]
          # @param feature_keys [Array<Symbol>]
          # @return [void]
          # @note The work item type lookup in the policy resolves the project from the namespace, not the work item.
          def preload_dates_sourcing_projects(work_items, feature_keys)
            return unless current_user

            project_namespaces = dates_sourcing_work_items(work_items, feature_keys)
              .map(&:namespace).grep(::Namespaces::ProjectNamespace)
            ::ActiveRecord::Associations::Preloader.new(records: project_namespaces, associations: :project).call
            nil
          end

          # @param work_items [Array<WorkItem>]
          # @param feature_keys [Array<Symbol>]
          # @return [Array<WorkItem>]
          def dates_sourcing_work_items(work_items, feature_keys)
            return [] unless feature_keys.include?(:start_and_due_date)

            work_items.filter_map(&:dates_source).flat_map do |source|
              [source.start_date_sourcing_work_item, source.due_date_sourcing_work_item]
            end.compact
          end

          # @param work_items [Array<WorkItem>]
          # @param feature_keys [Array<Symbol>]
          # @return [Array<Milestone>]
          def dates_sourcing_milestones(work_items, feature_keys)
            return [] unless feature_keys.include?(:start_and_due_date)

            work_items.filter_map(&:dates_source).flat_map do |source|
              [source.start_date_sourcing_milestone, source.due_date_sourcing_milestone]
            end.compact
          end

          def preload_blocked_by_counts(work_items)
            return {} if work_items.empty?

            ::WorkItems::RelatedWorkItemLink
              .blocked_issuables_for_collection(work_items.map(&:id))
              .each_with_object({}) { |row, hash| hash[row.blocked_issue_id] = row.count.to_i }
          end
        end
      end
    end
  end
end
