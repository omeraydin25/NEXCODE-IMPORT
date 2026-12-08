# frozen_string_literal: true

module ComplianceManagement
  module Groups
    module ComplianceViolations
      class ExportService
        BATCH_SIZE = 25
        TARGET_FILESIZE = 15.megabytes
        CSV_ASSOCIATIONS = [:project, :namespace, { compliance_control: { compliance_requirement: :framework } }].freeze

        def initialize(user:, group:)
          @user = user
          @group = group
        end

        def execute
          return ServiceResponse.error(message: 'namespace must be a group') unless group.is_a?(Group)
          return ServiceResponse.error(message: "Access to group denied for user with ID: #{user.id}") unless allowed?

          ServiceResponse.success(payload: csv_builder.render(TARGET_FILESIZE))
        end

        def email_export
          ComplianceManagement::Groups::ComplianceViolationsExportMailerWorker.perform_async(user.id, group.id)

          ServiceResponse.success
        end

        private

        attr_reader :user, :group

        def csv_builder
          @csv_builder ||= CsvBuilder.new(rows, csv_header, CSV_ASSOCIATIONS)
        end

        def allowed?
          Ability.allowed?(user, :read_compliance_violations_report, group)
        end

        def model
          ::ComplianceManagement::Projects::ComplianceViolation
        end

        # @note Lazy, so CsvBuilder stops reading batches once TARGET_FILESIZE is reached.
        def rows
          Enumerator.new do |yielder|
            iterator.each_batch(of: BATCH_SIZE) do |batch|
              load_batch_with_associations(batch).each { |violation| yielder << violation }
            end
          end
        end

        def iterator
          Gitlab::Pagination::Keyset::Iterator.new(
            scope: model.order_by_created_at_and_id(:desc),
            in_operator_optimization_options: {
              array_scope: group.self_and_descendant_ids,
              array_mapping_scope: model.method(:in_optimization_array_mapping_scope),
              finder_query: model.method(:in_optimization_finder_query)
            }
          )
        end

        def load_batch_with_associations(batch)
          violations = batch.to_a
          ActiveRecord::Associations::Preloader.new(records: violations, associations: CSV_ASSOCIATIONS).call
          preload_audit_events(violations)
          violations
        end

        # @note `audit_event` is not an association, so the Preloader cannot load it.
        def preload_audit_events(violations)
          violations.group_by(&:audit_event_class).each do |audit_event_class, class_violations|
            next unless audit_event_class

            audit_events = audit_event_class.id_in(class_violations.map(&:audit_event_id)).index_by(&:id)
            audit_events.each_value(&:lazy_author)

            class_violations.each { |violation| violation.audit_event = audit_events[violation.audit_event_id] }
          end
        end

        def csv_header
          {
            "Detected at" => ->(violation) { violation.created_at&.strftime('%Y-%m-%d %H:%M:%S') },
            "Violation ID" => 'id',
            "Status" => 'status',
            "Framework" => ->(violation) { violation.framework&.name },
            "Compliance Control" => ->(violation) { violation.compliance_control&.name },
            "Compliance Requirement" => ->(violation) { violation.requirement&.name },
            "Audit Event ID" => ->(violation) { violation.audit_event&.id },
            "Audit Event Author" => ->(violation) { violation.audit_event&.author&.name },
            "Audit Event Type" => ->(violation) { violation.audit_event&.entity_type },
            "Audit Event Name" => ->(violation) { violation.audit_event&.event_name },
            "Audit Event Message" => ->(violation) {
              details = violation.audit_event&.details
              details&.dig(:custom_message) || details&.to_s
            },
            "Project ID" => 'project_id'
          }
        end
      end
    end
  end
end
