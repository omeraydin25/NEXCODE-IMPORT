# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ComplianceManagement::Groups::ComplianceViolations::ExportService,
  feature_category: :compliance_management do
  let_it_be(:user) { create(:user) }
  let_it_be(:group) { create(:group) }
  let_it_be(:project) { create(:project, group: group) }
  let_it_be(:compliance_framework) { create(:compliance_framework, namespace: group) }
  let_it_be(:compliance_requirement) { create(:compliance_requirement, framework: compliance_framework) }
  let_it_be(:compliance_control) do
    create(:compliance_requirements_control, compliance_requirement: compliance_requirement)
  end

  let_it_be(:audit_event) do
    create(:audit_events_project_audit_event, project_id: project.id,
      details: { message: 'foo_bar_420.69' }
    )
  end

  let_it_be(:violation) do
    create(:project_compliance_violation,
      audit_event_table_name: :project_audit_events,
      project: project, namespace: group, compliance_control: compliance_control, audit_event_id: audit_event.id)
  end

  subject(:service) { described_class.new(user: user, group: group) }

  describe '#execute' do
    before do
      stub_licensed_features(group_level_compliance_violations_report: true)
    end

    context 'when user has permission' do
      def export
        described_class.new(user: user, group: group).execute
      end

      def violation_ids(payload)
        CSV.parse(payload, headers: true).map { |row| row['Violation ID'].to_i }
      end

      it 'returns success with CSV data' do
        headers = [
          "Detected at",
          "Violation ID",
          "Status",
          "Framework",
          "Compliance Control",
          "Compliance Requirement",
          "Audit Event ID",
          "Audit Event Author",
          "Audit Event Type",
          "Audit Event Name",
          "Audit Event Message",
          "Project ID"
        ]
        group.add_owner(user)
        result = service.execute

        expect(result).to be_success
        expect(result.payload).to be_present
        expect(result.payload).to include(headers.join(','))
      end

      it 'includes violation data in CSV' do
        group.add_owner(user)
        result = service.execute

        expect(result.payload).to include(violation.id.to_s)
        expect(result.payload).to include(violation.status)
        expect(result.payload).to include(violation.project_id.to_s)
        expect(result.payload).to include(violation.created_at.strftime('%Y-%m-%d %H:%M:%S'))
        expect(result.payload).to include(audit_event.id.to_s)
        expect(result.payload).to include(audit_event.entity_type.to_s)
        expect(result.payload).to include(audit_event.event_name.to_s)
        expect(result.payload).to include('foo_bar_420.69')
      end

      context 'with multiple violations' do
        let_it_be(:two_days_ago) { 2.days.ago }

        let_it_be(:tied_older_id_violation) do
          create(:project_compliance_violation, project: project, namespace: group,
            compliance_control: compliance_control, created_at: two_days_ago)
        end

        let_it_be(:tied_newer_id_violation) do
          create(:project_compliance_violation, project: project, namespace: group,
            compliance_control: compliance_control, created_at: two_days_ago)
        end

        let_it_be(:middle_violation) do
          create(:project_compliance_violation, project: project, namespace: group,
            compliance_control: compliance_control, created_at: 1.day.ago)
        end

        before_all do
          group.add_owner(user)
        end

        it 'orders rows by created_at and id descending' do
          expect(violation_ids(export.payload)).to eq([
            violation.id, middle_violation.id, tied_newer_id_violation.id, tied_older_id_violation.id
          ])
        end

        it 'stops reading violations once the file size cap is reached' do
          stub_const("#{described_class}::BATCH_SIZE", 1)
          stub_const("#{described_class}::TARGET_FILESIZE", 1)
          violations_count = ComplianceManagement::Projects::ComplianceViolation.count

          recorder = ActiveRecord::QueryRecorder.new { export }
          violation_queries = recorder.log.grep(/FROM "project_compliance_violations"/)

          expect(violation_queries.size).to be < violations_count
        end

        it 'does not query audit events or their authors per row' do
          create_group_audit_event_violation = -> do
            create(:project_compliance_violation, project: project, namespace: group,
              compliance_control: compliance_control, audit_event_table_name: :group_audit_events,
              audit_event_id: create(:audit_events_group_audit_event, group_id: group.id).id)
          end

          create_group_audit_event_violation.call
          export
          BatchLoader::Executor.clear_current
          control = ActiveRecord::QueryRecorder.new { export }

          create(:project_compliance_violation, project: project, namespace: group,
            compliance_control: compliance_control)
          create_group_audit_event_violation.call
          BatchLoader::Executor.clear_current

          expect { export }.not_to exceed_query_limit(control)
        end
      end

      context 'with violations outside the group or without an audit event' do
        let_it_be(:subgroup) { create(:group, parent: group) }
        let_it_be(:subgroup_violation) do
          create(:project_compliance_violation, project: create(:project, group: subgroup), namespace: subgroup,
            compliance_control: compliance_control)
        end

        let_it_be(:other_group_violation) { create(:project_compliance_violation) }

        let_it_be(:violation_without_audit_event) do
          create(:project_compliance_violation, project: project, namespace: group,
            compliance_control: compliance_control).tap do |violation|
            AuditEvents::ProjectAuditEvent.id_in(violation.audit_event_id).delete_all
          end
        end

        let_it_be(:violation_with_unmapped_audit_event_table) do
          create(:project_compliance_violation, project: project, namespace: group,
            compliance_control: compliance_control).tap do |violation|
            unmapped_table = ComplianceManagement::Projects::ComplianceViolation.audit_event_table_names.values.max + 1
            ComplianceManagement::Projects::ComplianceViolation.id_in(violation.id)
              .update_all(audit_event_table_name: unmapped_table)
          end
        end

        before_all do
          group.add_owner(user)
        end

        it 'includes subgroup violations and excludes other groups' do
          ids = violation_ids(export.payload)

          expect(ids).to include(subgroup_violation.id)
          expect(ids).not_to include(other_group_violation.id)
        end

        it 'renders a violation whose audit event was deleted with blank audit event columns' do
          row = CSV.parse(export.payload, headers: true).find do |csv_row|
            csv_row['Violation ID'].to_i == violation_without_audit_event.id
          end

          expect(row['Audit Event ID']).to be_nil
          expect(row['Project ID'].to_i).to eq(project.id)
        end

        it 'renders a violation with an unmapped audit event table with blank audit columns', :aggregate_failures do
          row = CSV.parse(export.payload, headers: true).find do |csv_row|
            csv_row['Violation ID'].to_i == violation_with_unmapped_audit_event_table.id
          end

          expect(row['Audit Event ID']).to be_nil
          expect(row['Project ID'].to_i).to eq(project.id)
        end
      end
    end

    context 'when user does not have permission' do
      it 'returns error' do
        result = service.execute

        expect(result).to be_error
        expect(result.message).to include("Access to group denied for user with ID: #{user.id}")
      end
    end

    context 'when namespace is not a group' do
      let(:namespace) { create(:user_namespace) }

      subject(:service) { described_class.new(user: user, group: namespace) }

      it 'returns error' do
        result = service.execute

        expect(result).to be_error
        expect(result.message).to eq('namespace must be a group')
      end
    end
  end

  describe '#email_export' do
    it 'enqueues the mailer worker' do
      group.add_owner(user)
      expect(ComplianceManagement::Groups::ComplianceViolationsExportMailerWorker)
        .to receive(:perform_async).with(user.id, group.id)

      result = service.email_export

      expect(result).to be_success
    end
  end
end
