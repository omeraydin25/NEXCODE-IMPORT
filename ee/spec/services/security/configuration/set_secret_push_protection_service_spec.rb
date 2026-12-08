# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::Configuration::SetSecretPushProtectionService, feature_category: :secret_detection do
  describe '#execute' do
    let_it_be(:security_setting) { create(:project_security_setting, secret_push_protection_enabled: false) }
    let_it_be(:current_user) { create(:user, :admin) }
    let_it_be(:project) { security_setting.project }

    it 'returns attribute value' do
      expect(described_class.execute(current_user: current_user, project: project,
        enable: true)).to have_attributes(errors: be_blank, payload: include(enabled: true))
      expect(described_class.execute(current_user: current_user, project: project,
        enable: false)).to have_attributes(errors: be_blank, payload: include(enabled: false))
    end

    it 'changes the attribute' do
      expect { described_class.execute(current_user: current_user, project: project, enable: true) }
        .to change { security_setting.reload.secret_push_protection_enabled }
        .from(false).to(true)
      expect { described_class.execute(current_user: current_user, project: project, enable: true) }
        .not_to change { security_setting.reload.secret_push_protection_enabled }
      expect { described_class.execute(current_user: current_user, project: project, enable: false) }
        .to change { security_setting.reload.secret_push_protection_enabled }
        .from(true).to(false)
      expect { described_class.execute(current_user: current_user, project: project, enable: false) }
        .not_to change { security_setting.reload.secret_push_protection_enabled }
    end

    context 'when security_setting record does not yet exist' do
      let_it_be(:project_without_security_setting) { create(:project) }

      before do
        project_without_security_setting.security_setting.delete
      end

      it 'creates the necessary record and updates the record appropriately' do
        expect(described_class.execute(current_user: current_user, project: project_without_security_setting.reload,
          enable: true)).to have_attributes(errors: be_blank, payload: include(enabled: true))
      end
    end

    context 'when attribute changes from false to true' do
      it 'creates an audit event with the correct message' do
        expect { described_class.execute(current_user: current_user, project: project, enable: true) }
          .to change { AuditEventReader.count }.by(1)
        expect(AuditEventReader.last.details[:custom_message]).to eq(
          "Secret push protection has been enabled")
      end
    end

    context 'when attribute changes from true to false' do
      let(:security_setting2) { create(:project_security_setting, secret_push_protection_enabled: true) }
      let(:project2) { security_setting2.project }

      it 'creates an audit event with the correct message' do
        expect { described_class.execute(current_user: current_user, project: project2, enable: false) }
          .to change { AuditEventReader.count }.by(1)
        expect(AuditEventReader.last.details[:custom_message]).to eq(
          "Secret push protection has been disabled")
      end
    end

    context 'when secret push protection is enforced at instance-level' do
      before do
        Gitlab::CurrentSettings.update!(secret_push_protection_enforced: true)
      end

      it 'returns an error when trying to disable secret push protection' do
        expect(described_class.execute(current_user: current_user, project: project, enable: false))
          .to have_attributes(errors: be_present, payload: include(enabled: nil))
      end

      it 'does not change the attribute' do
        expect { described_class.execute(current_user: current_user, project: project, enable: false) }
          .not_to change { security_setting.reload.secret_push_protection_enabled }
      end
    end

    context 'with a settings change policy on secret_push_protection_enabled',
      feature_category: :security_policy_management do
      include_context 'with a settings change policy on secret_push_protection_enabled'

      let_it_be_with_reload(:gated_setting) { gated_project.security_setting }

      it 'refuses a non-compliant change, naming the policy', :aggregate_failures do
        stub_violation

        response = described_class.execute(current_user: current_user, project: gated_project, enable: true)

        expect(response.errors.sole)
          .to eq("The setting secret_push_protection_enabled is locked by the policy 'SPP baseline'.")
        expect(response.payload).to include(enabled: nil)
        expect(response.payload).not_to have_key(:warnings)
        expect(gated_setting.reload.secret_push_protection_enabled).to be(false)
      end

      context 'when the policy mode is warn' do
        let(:policy_mode) { :warn }

        it 'saves the change and returns the warning message', :aggregate_failures do
          stub_violation

          response = described_class.execute(current_user: current_user, project: gated_project, enable: true)

          expect(response.errors).to be_blank
          expect(response.payload[:warnings].sole).to eq(
            "The change to the setting secret_push_protection_enabled would be blocked by the policy " \
              "'SPP baseline' if the policy were in enforce mode.")
          expect(gated_setting.reload.secret_push_protection_enabled).to be(true)
        end

        it 'appends the policy author message to the warning', :aggregate_failures do
          stub_settings_gate_evaluation(policy: policy, setting: 'secret_push_protection_enabled',
            expected: false, actual: true, message: 'Coordinate with the security team first.')

          response = described_class.execute(current_user: current_user, project: gated_project, enable: true)

          expect(response.payload[:warnings].sole).to eq(
            "The change to the setting secret_push_protection_enabled would be blocked by the policy " \
              "'SPP baseline' if the policy were in enforce mode. Coordinate with the security team first.")
          expect(gated_setting.reload.secret_push_protection_enabled).to be(true)
        end
      end

      it 'passes a change no policy objects to', :aggregate_failures do
        allow(Govern::PolicyEngine::EvaluateService).to receive(:new).and_return(
          instance_double(Govern::PolicyEngine::EvaluateService,
            execute: Govern::PolicyEngine::EvaluateService::Result.new(verdict: :allow))
        )

        response = described_class.execute(current_user: current_user, project: gated_project, enable: true)

        expect(response.errors).to be_blank
        expect(response.payload).to include(warnings: [])
        expect(gated_setting.reload.secret_push_protection_enabled).to be(true)
      end

      it 'returns the undecided message and tracks a fault in the evaluation', :aggregate_failures do
        allow(Govern::PolicyEngine::EvaluateService).to receive(:new).and_raise(StandardError, 'engine fault')
        expect(Gitlab::ErrorTracking).to receive(:track_exception)
          .with(kind_of(StandardError), subject_id: gated_project.id)

        response = described_class.execute(current_user: current_user, project: gated_project, enable: true)

        expect(response.errors.sole).to eq(
          s_('PolicyStore|Update rejected because security policies failed to evaluate.'))
        expect(gated_setting.reload.secret_push_protection_enabled).to be(false)
      end

      it 'refuses the change when the evaluation is undecided', :aggregate_failures do
        stub_settings_gate_fault

        response = described_class.execute(current_user: current_user, project: gated_project, enable: true)

        expect(response.errors.sole).to eq(
          s_('PolicyStore|Update rejected because security policies failed to evaluate.'))
        expect(response.payload).not_to have_key(:warnings)
        expect(gated_setting.reload.secret_push_protection_enabled).to be(false)
      end

      it 'runs no evaluation when the value does not change' do
        expect(Govern::PolicyEngine::EvaluateService).not_to receive(:new)

        described_class.execute(current_user: current_user, project: gated_project, enable: false)
      end

      context 'with a git push scan profile attached' do
        let_it_be(:push_profile) do
          create(:security_scan_profile, namespace: group, scan_type: :secret_detection).tap do |profile|
            create(:security_scan_profile_trigger, scan_profile: profile, trigger_type: :git_push_event)
            create(:security_scan_profile_project, project: gated_project, scan_profile: profile)
          end
        end

        before do
          stub_licensed_features(secret_push_protection: true, security_orchestration_policies: true,
            security_scan_profiles: true)
        end

        it 'runs no evaluation for a toggle the profile keeps secret push protection on through', :aggregate_failures do
          expect(Govern::PolicyEngine::EvaluateService).not_to receive(:new)

          response = described_class.execute(current_user: current_user, project: gated_project, enable: true)

          expect(response.errors).to be_blank
          expect(gated_setting.reload.secret_push_protection_enabled).to be(true)
        end

        it 'disables the setting under a lock-on policy, because the profile keeps secret push protection on',
          :aggregate_failures do
          stub_settings_gate_lock(policy: policy, setting: 'secret_push_protection_enabled', value: true)
          gated_setting.update!(secret_push_protection_enabled: true)

          response = described_class.execute(current_user: current_user, project: gated_project, enable: false)

          expect(response.errors).to be_blank
          expect(gated_setting.reload.secret_push_protection_enabled).to be(false)
        end
      end
    end

    context 'when fields are invalid' do
      it 'returns nil and error' do
        expect(described_class.execute(current_user: current_user, project: project,
          enable: nil)).to have_attributes(errors: be_present, payload: include(enabled: nil))
      end

      it 'does not change the attribute' do
        expect { described_class.execute(current_user: current_user, project: project, enable: nil) }
          .not_to change { security_setting.reload.secret_push_protection_enabled }
      end
    end
  end
end
