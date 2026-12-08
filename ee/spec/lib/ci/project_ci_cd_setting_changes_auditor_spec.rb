# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ci::ProjectCiCdSettingChangesAuditor, feature_category: :continuous_integration do
  using RSpec::Parameterized::TableSyntax
  describe '#execute' do
    let_it_be(:user, freeze: false) { create(:user) }
    let_it_be(:group, freeze: false) { create(:group) }
    let_it_be(:project, freeze: false) do
      create(
        :project,
        group: group
      )
    end

    let_it_be(:ci_cd_settings, freeze: false) { project.ci_cd_settings }
    let_it_be(:project_ci_cd_setting_changes_auditor, freeze: false) do
      described_class.new(user, ci_cd_settings, project)
    end

    before do
      stub_licensed_features(extended_audit_events: true, external_audit_events: true)
      create(:audit_events_group_external_streaming_destination, group: group)
    end

    context 'when auditable boolean column is changed' do
      columns = %w[merge_trains_enabled merge_pipelines_enabled]
      columns.each do |column|
        context 'when column changes from boolean' do
          where(:prev_value, :new_value) do
            true  | false
            false | true
          end

          before do
            project.ci_cd_settings.update_attribute(column, prev_value)
            project.ci_cd_settings.update_attribute(column, new_value)
          end

          with_them do
            it 'creates an audit event' do
              expect { project_ci_cd_setting_changes_auditor.execute }.to change { AuditEventReader.count }.by(1)
              expect(AuditEventReader.last.details).to include({
                change: column,
                from: prev_value,
                to: new_value
              })
            end

            it 'streams correct audit event', :aggregate_failures do
              event_name = "project_cicd_#{column}_updated"
              expect(AuditEvents::AuditEventStreamingWorker).to receive(:perform_async)
                .with(event_name, anything, anything)
              project_ci_cd_setting_changes_auditor.execute
            end
          end
        end

        context 'when column changes to false from nil' do
          before do
            project.ci_cd_settings.update_attribute(column, nil)
          end

          it 'does not create an audit event' do
            project.ci_cd_settings.update_attribute(column, false)

            expect { project_ci_cd_setting_changes_auditor.execute }.not_to change { AuditEventReader.count }
          end
        end
      end
    end

    context 'when a security-relevant setting is changed' do
      where(:column, :from_value, :to_value) do
        'pipeline_variables_minimum_override_role'      | 'developer'                   | 'no_one_allowed'
        'allow_fork_pipelines_to_run_in_parent_project' | true                          | false
        'push_repository_for_job_token_allowed'         | false                         | true
        'id_token_sub_claim_components'                 | %w[project_path ref_type ref] | %w[project_path ref]
        'delete_pipelines_in_seconds'                   | 1.day.to_i                    | 2.days.to_i
      end

      with_them do
        before do
          project.ci_cd_settings.update_attribute(column, from_value)
          project.ci_cd_settings.update_attribute(column, to_value)
        end

        it 'creates an audit event' do
          expect { project_ci_cd_setting_changes_auditor.execute }.to change { AuditEventReader.count }.by(1)
          expect(AuditEventReader.last.details).to include(
            change: described_class::SECURITY_COLUMNS[column.to_sym],
            from: from_value,
            to: to_value
          )
        end

        it 'streams the audit event' do
          expect(AuditEvents::AuditEventStreamingWorker).to receive(:perform_async)
            .with("project_cicd_#{column}_updated", anything, anything)

          project_ci_cd_setting_changes_auditor.execute
        end
      end

      # The SECURITY_COLUMNS are NOT NULL or integer columns, so a blank-to-blank
      # change can't be saved. Apply the change in memory to test the guard.
      context 'when the setting changes between blank values' do
        before do
          ci_cd_settings.id_token_sub_claim_components = []
          ci_cd_settings.changes_applied
          ci_cd_settings.id_token_sub_claim_components = nil
          ci_cd_settings.changes_applied
        end

        after do
          ci_cd_settings.reload
        end

        it 'does not create an audit event' do
          expect(ci_cd_settings.previous_changes).to have_key(:id_token_sub_claim_components)
          expect { project_ci_cd_setting_changes_auditor.execute }.not_to change { AuditEventReader.count }
        end
      end

      context 'when automatic pipeline cleanup is turned on from blank' do
        before do
          project.ci_cd_settings.update_attribute(:delete_pipelines_in_seconds, nil)
          project.ci_cd_settings.update_attribute(:delete_pipelines_in_seconds, 1.day.to_i)
        end

        it 'creates an audit event' do
          expect { project_ci_cd_setting_changes_auditor.execute }.to change { AuditEventReader.count }.by(1)
          expect(AuditEventReader.last.details).to include(
            change: 'automatic pipeline cleanup',
            from: nil,
            to: 1.day.to_i
          )
        end
      end
    end
  end
end
