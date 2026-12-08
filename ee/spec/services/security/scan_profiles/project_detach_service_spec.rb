# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::ScanProfiles::ProjectDetachService, feature_category: :security_testing_configuration do
  let_it_be(:root_group) { create(:group) }
  let_it_be(:user) { create(:user) }
  let_it_be(:project1) { create(:project, namespace: root_group) }
  let_it_be(:project2) { create(:project, namespace: root_group) }
  let_it_be(:project3) { create(:project, namespace: root_group) }
  let_it_be(:profile) do
    create(:security_scan_profile, namespace: root_group, scan_type: :secret_detection)
  end

  let_it_be(:other_profile) do
    create(:security_scan_profile, namespace: root_group, scan_type: :sast, name: 'Other Profile')
  end

  subject(:execute_service) { described_class.execute(profile: profile, current_user: user, projects: projects) }

  shared_examples 'does not schedule the analyzer status update worker' do
    it 'does not schedule the analyzer status update worker' do
      expect(Security::AnalyzersStatus::ScheduleSettingChangedUpdateWorker).not_to receive(:perform_async)

      execute_service
    end
  end

  shared_examples 'returns no errors' do
    it 'returns no errors' do
      result = execute_service

      expect(result[:errors]).to be_empty
    end
  end

  describe '.execute' do
    context 'when projects is empty' do
      let(:projects) { [] }

      it 'returns an error' do
        result = execute_service

        expect(result[:errors]).to include('At least one project must be provided')
      end
    end

    context 'when too many projects are provided' do
      let(:projects) { [project1, project2] }

      before do
        stub_const("#{described_class}::MAX_PROJECTS", 1)
      end

      it 'returns an error' do
        result = execute_service

        expect(result[:errors]).to include(
          "Cannot detach profile from more than #{described_class::MAX_PROJECTS} items at once."
        )
      end
    end

    context 'when projects have the profile attached' do
      let(:projects) { [project1, project2] }

      before do
        create(:security_scan_profile_project, scan_profile: profile, project: project1)
        create(:security_scan_profile_project, scan_profile: profile, project: project2)
      end

      it 'detaches the profile from all projects' do
        expect { execute_service }.to change { Security::ScanProfileProject.count }.by(-2)

        expect(Security::ScanProfileProject.by_project_id(project1).for_scan_profiles(profile)).not_to exist
        expect(Security::ScanProfileProject.by_project_id(project2).for_scan_profiles(profile)).not_to exist
      end

      it 'marks profile statuses as not_configured while preserving last_scan_at' do
        last_scan = 1.day.ago

        [project1, project2].each do |proj|
          create(:scan_profile_project_status,
            project: proj,
            scan_profile: profile,
            status: :success,
            consecutive_failure_count: 0,
            consecutive_success_count: 5,
            last_scan_at: last_scan
          )
        end

        execute_service

        statuses = Security::ScanProfileProjectStatus.where(
          project_id: [project1.id, project2.id],
          security_scan_profile_id: profile.id
        ).index_by(&:project_id)

        expect(statuses.keys).to match_array([project1.id, project2.id])

        statuses.each_value do |status|
          expect(status).to have_attributes(
            status: 'not_configured',
            consecutive_failure_count: 0,
            consecutive_success_count: 0
          )
          expect(status.last_scan_at).to be_within(1.second).of(last_scan)
        end
      end

      it_behaves_like 'returns no errors'

      it 'schedules the analyzer status update worker' do
        expect(Security::AnalyzersStatus::ScheduleSettingChangedUpdateWorker).to receive(:perform_async)
          .with(contain_exactly(project1.id, project2.id), profile.scan_type)

        execute_service
      end

      it 'does not schedule the triage coverage update worker for a non-remediation scan type' do
        expect(Security::TriageCoverage::ScheduleUpdateWorker).not_to receive(:perform_async)

        execute_service
      end
    end

    context 'when profile scan_type is a remediation type' do
      let(:profile) { create(:security_scan_profile, :triage_and_remediation, namespace: root_group) }
      let(:projects) { [project1, project2] }

      before do
        create(:security_scan_profile_project, scan_profile: profile, project: project1)
        create(:security_scan_profile_project, scan_profile: profile, project: project2)
      end

      it 'schedules the triage coverage update worker for detached projects' do
        expect(Security::TriageCoverage::ScheduleUpdateWorker).to receive(:perform_async)
          .with(contain_exactly(project1.id, project2.id))

        execute_service
      end
    end

    context 'when some projects do not have the profile attached' do
      let(:projects) { [project1, project2] }

      before do
        create(:security_scan_profile_project, scan_profile: profile, project: project1)
      end

      it 'detaches only from projects that have the profile' do
        expect { execute_service }.to change { Security::ScanProfileProject.count }.by(-1)

        expect(Security::ScanProfileProject.by_project_id(project1).for_scan_profiles(profile)).not_to exist
      end

      it 'schedules the analyzer status update worker only for detached projects' do
        expect(Security::AnalyzersStatus::ScheduleSettingChangedUpdateWorker).to receive(:perform_async)
          .with([project1.id], profile.scan_type)

        execute_service
      end

      it_behaves_like 'returns no errors'
    end

    context 'when no projects have the profile attached' do
      let(:projects) { [project1, project2] }

      it 'does not change any record' do
        expect { execute_service }.not_to change { Security::ScanProfileProject.count }
      end

      it_behaves_like 'returns no errors'
      it_behaves_like 'does not schedule the analyzer status update worker'
    end

    context 'when projects have other profiles attached' do
      let(:projects) { [project1] }

      before do
        create(:security_scan_profile_project, scan_profile: profile, project: project1)
        create(:security_scan_profile_project, scan_profile: other_profile, project: project1)
      end

      it 'only detaches the specified profile' do
        expect { execute_service }.to change { Security::ScanProfileProject.count }.by(-1)

        expect(Security::ScanProfileProject.by_project_id(project1).for_scan_profiles(profile)).not_to exist
        expect(Security::ScanProfileProject.by_project_id(project1).for_scan_profiles(other_profile)).to exist
      end

      it 'schedules the analyzer status update worker only for detached projects' do
        expect(Security::AnalyzersStatus::ScheduleSettingChangedUpdateWorker).to receive(:perform_async)
          .with([project1.id], profile.scan_type)

        execute_service
      end

      it_behaves_like 'returns no errors'
    end

    context 'when an error occurs' do
      let(:projects) { [project1] }

      before do
        allow(Security::ScanProfileProject).to receive(:by_project_id).and_raise(StandardError, 'Database error')
      end

      it 'raises the error in development/test environment' do
        expect { execute_service }.to raise_error(StandardError, 'Database error')
      end

      context 'when not in development environment' do
        before do
          allow(Gitlab::ErrorTracking).to receive(:track_and_raise_for_dev_exception) do |e|
            Gitlab::ErrorTracking.track_exception(e)
          end
        end

        it 'returns an error result without raising' do
          result = execute_service

          expect(result[:errors]).to include('An error has occurred during profile detachment')
        end

        it 'tracks the exception' do
          expect(Gitlab::ErrorTracking).to receive(:track_exception)
            .with(an_instance_of(StandardError))

          execute_service
        end
      end
    end

    context 'with audit events', :request_store do
      let(:projects) { [project1, project2] }

      before do
        create(:security_scan_profile_project, scan_profile: profile, project: project1)
        create(:security_scan_profile_project, scan_profile: profile, project: project2)
      end

      it 'creates audit events for detached projects' do
        expect { execute_service }.to change { AuditEventReader.count }.by(2)
      end

      it 'creates audit events with correct attributes' do
        execute_service

        audit_event = AuditEventReader.last
        expect(audit_event.details).to include(
          event_name: 'security_scan_profile_detached_from_project',
          organization_id: project1.organization_id,
          author_name: user.name,
          profile_id: profile.id,
          profile_name: profile.name,
          scan_type: profile.scan_type
        )
        expect(audit_event.details[:project_id]).to be_in([project1.id, project2.id])
        expect(audit_event.details[:project_path]).to be_in([project1.full_path, project2.full_path])
        expect(audit_event.details[:custom_message]).to start_with("Detached security scan profile '#{profile.name}'")
      end

      context 'when no projects have the profile attached' do
        before do
          Security::ScanProfileProject.where(scan_profile: profile).delete_all
        end

        it 'does not create audit events' do
          expect { execute_service }.not_to change { AuditEventReader.count }
        end
      end

      context 'when detached project IDs do not match provided projects' do
        before do
          Security::ScanProfileProject.where(scan_profile: profile).delete_all
          # Simulate a scenario where the delete returns IDs that don't match the provided projects
          allow_next_instance_of(described_class) do |instance|
            allow(instance).to receive(:delete_and_return_project_ids).and_return([999_999])
          end
        end

        it 'does not create audit events' do
          expect { execute_service }.not_to change { AuditEventReader.count }
        end
      end
    end
  end

  describe 'settings change gate', feature_category: :security_policy_management do
    include Govern::SettingsGateHelpers

    let_it_be(:gate_group) do
      create(:group).tap { |group| group.namespace_settings.update!(policy_store_experiment_enabled: true) }
    end

    let_it_be_with_reload(:locked_project) { create(:project, group: gate_group) }
    let_it_be(:push_profile) do
      create(:security_scan_profile, namespace: gate_group, scan_type: :secret_detection, name: 'Push',
        scan_profile_triggers_attributes: [{ trigger_type: :git_push_event }])
    end

    # Stamped with the opted-in group: the batch policy set drops a policy
    # whose container has not opted in.
    let_it_be(:policy) do
      create(:govern_policy, namespace: gate_group, organization: gate_group.organization,
        trigger_type: 'project.before_settings_update', mode: :enforce, name: 'SPP baseline',
        rules: [{ 'type' => 'setting_validation', 'rego' => 'package governance',
                  'value' => { 'setting' => 'secret_push_protection_enabled', 'value' => true } }])
    end

    subject(:execute_service) do
      described_class.execute(profile: push_profile, current_user: user, projects: [locked_project])
    end

    before do
      stub_application_setting(policy_store_experiment_enabled: true)
      stub_licensed_features(secret_push_protection: true, security_orchestration_policies: true,
        security_scan_profiles: true)
      stub_feature_flags(security_policies_v2: true)
      locked_project.security_setting.update!(secret_push_protection_enabled: false)
      create(:security_scan_profile_project, project: locked_project, scan_profile: push_profile)
    end

    context 'when a policy locks secret push protection on' do
      before do
        stub_settings_gate_lock(policy: policy, setting: 'secret_push_protection_enabled', value: true)
      end

      it 'refuses to detach the git push profile', :aggregate_failures do
        expect(execute_service[:errors]).to contain_exactly(
          "Project '#{locked_project.name}' (#{locked_project.full_path}): " \
            "The setting secret_push_protection_enabled is locked by the policy 'SPP baseline'.")
        expect(locked_project.security_scan_profiles).to contain_exactly(push_profile)
      end

      it 'detaches the profile when the project setting keeps secret push protection on', :aggregate_failures do
        locked_project.security_setting.update!(secret_push_protection_enabled: true)

        expect(execute_service[:errors]).to be_empty
        expect(locked_project.security_scan_profiles).to be_empty
      end

      context 'when the project holds another git push profile' do
        let_it_be(:other_push_profile) do
          create(:security_scan_profile, namespace: gate_group, scan_type: :secret_detection, name: 'Push 2',
            scan_profile_triggers_attributes: [{ trigger_type: :git_push_event }])
        end

        before do
          create(:security_scan_profile_project, project: locked_project, scan_profile: other_push_profile)
        end

        it 'detaches the profile', :aggregate_failures do
          expect(execute_service[:errors]).to be_empty
          expect(locked_project.security_scan_profiles).to contain_exactly(other_push_profile)
        end

        it 'withholds the project when a concurrent detach removes the other profile after the gate',
          :aggregate_failures do
          allow(Security::ScanProfileProject).to receive(:lock_git_push_links).and_wrap_original do |method, *args|
            Security::ScanProfileProject.for_scan_profiles(other_push_profile.id).delete_all
            method.call(*args)
          end

          expect(execute_service[:errors]).to contain_exactly(
            "Project '#{locked_project.name}' (#{locked_project.full_path}): " \
              "Update rejected because security policies failed to evaluate.")
          expect(locked_project.security_scan_profiles).to contain_exactly(push_profile)
        end
      end

      context 'when the profile has no git push trigger' do
        let_it_be(:scheduled_profile) do
          create(:security_scan_profile, namespace: gate_group, scan_type: :secret_detection, name: 'Scheduled')
        end

        it 'detaches the profile without evaluating the policy', :aggregate_failures do
          Security::ScanProfileProject.by_project_id(locked_project.id).delete_all
          create(:security_scan_profile_project, project: locked_project, scan_profile: scheduled_profile)

          expect(::Gitlab::PolicyStore).not_to receive(:list)

          result = described_class.execute(profile: scheduled_profile, current_user: user, projects: [locked_project])

          expect(result[:errors]).to be_empty
          expect(locked_project.security_scan_profiles).to be_empty
        end
      end
    end

    context 'when a policy locks secret push protection off' do
      before do
        stub_settings_gate_lock(policy: policy, setting: 'secret_push_protection_enabled', value: false)
      end

      it 'detaches the git push profile', :aggregate_failures do
        expect(execute_service[:errors]).to be_empty
        expect(locked_project.security_scan_profiles).to be_empty
      end
    end
  end
end
