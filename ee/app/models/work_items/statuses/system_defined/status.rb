# frozen_string_literal: true

module WorkItems
  module Statuses
    module SystemDefined
      class Status
        include ActiveRecord::FixedItemsModel::Model
        include GlobalID::Identification
        include WorkItems::Statuses::Status
        include ::WorkItems::ConfigurableStatus

        ITEMS = [
          {
            id: 1,
            name: 'To do',
            color: '#737278',
            category: :to_do
          },
          {
            id: 2,
            name: 'In progress',
            color: '#1f75cb',
            category: :in_progress
          },
          {
            id: 3,
            name: 'Done',
            color: '#108548',
            category: :done
          },
          {
            id: 4,
            name: "Won't do",
            color: '#DD2B0E',
            category: :canceled
          },
          {
            id: 5,
            name: 'Duplicate',
            color: '#DD2B0E',
            category: :canceled,
            position: 10
          }
        ].freeze

        attribute :name, :string
        attribute :color, :string
        attribute :category
        # For custom statuses position will be on the join model between
        # custom lifecycle and custom status to allow modification per lifecycle.
        # We don't plan to change the position of the status for system defined lifecycles.
        attribute :position, :integer, default: 0

        class << self
          def find_by_name(status_name, partial_match: false)
            if partial_match
              normalized_name = status_name.downcase.strip
              all.select { |status| status.name.downcase.strip.include?(normalized_name) }
            else
              all.find { |status| status.matches_name?(status_name) }
            end
          end

          def sort_order_by_id
            all.each_with_object({}) do |status, hash|
              hash[status.id] = WorkItems::Statuses::SharedConstants::CATEGORIES[status.category]
            end
          end
        end

        def allowed_for_work_item?(work_item)
          return false unless work_item.present?

          type = work_item.work_item_type
          lifecycle = Lifecycle.of_work_item_base_type(type.base_type.to_sym)
          return false unless lifecycle.present?

          # A lifecycle-masked type must not be considered status-capable at the
          # validation layer while its status widget is unavailable, otherwise a
          # disabled type would not be fully dormant. Issue and task keep the
          # base-type behavior unchanged.
          return false if masked_type_without_status_widget?(type, work_item)

          lifecycle.has_status_id?(id)
        end

        def converted_status_in_namespace(namespace)
          return self if namespace.converted_statuses.blank?

          namespace.converted_statuses.find do |s|
            s.converted_from_system_defined_status_identifier == id
          end
        end

        def description
          nil
        end

        def matches_name?(other_name)
          name.casecmp(other_name) == 0
        end

        def in_use_in_namespace?(namespace, work_item_type_ids: nil)
          relation = WorkItem.joins(:namespace)
            .where(namespace_id: namespace.self_and_descendant_ids(skope: Namespace))
            .with_system_defined_status(self, namespace: namespace)

          relation = relation.where(work_item_type_id: work_item_type_ids) if work_item_type_ids

          relation.exists?
        end

        private

        # Only lifecycle-masked types are checked here; issue and task keep the
        # base-type-only behavior. A masked type requires the status widget to be
        # present, which composes BOTH the license and per-type availability,
        # so it stays disallowed when either is missing and stays fully dormant at
        # the validation layer.
        def masked_type_without_status_widget?(type, work_item)
          return false unless ::WorkItems::Statuses::Availability
            .lifecycle_masked_base_types.include?(type.base_type.to_s)

          resource_parent = work_item.resource_parent
          return true unless resource_parent

          type.widgets(resource_parent).none? { |widget_def| widget_def.widget_type == 'status' }
        end
      end
    end
  end
end
