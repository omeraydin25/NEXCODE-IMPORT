# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::DuoSettings::UpdateService, feature_category: :"self-hosted_models" do
  let_it_be(:organization) { create(:common_organization) }
  let_it_be(:user) { create(:admin) }

  let(:application_settings) { ::Gitlab::CurrentSettings.writable_application_settings }
  let(:duo_settings) { ::Ai::Setting.for_organization(organization) }

  let(:params) do
    { ai_gateway_url: "http://new-ai-gateway-url", duo_core_features_enabled: true, ai_gateway_timeout_seconds: 100 }
  end

  subject(:service_result) { described_class.new(params, current_user: user).execute }

  before do
    # So the caching behaves like it would in production
    stub_env('IN_MEMORY_APPLICATION_SETTINGS', 'false')
    application_settings

    stub_current_organization(organization)
  end

  describe '#execute', :enable_admin_mode do
    context 'when the row was changed after the settings were cached', :request_store do
      let(:params) { { ai_gateway_url: 'http://cached-ai-gateway-url' } }

      before do
        application_settings.update!(ai_gateway_url: 'http://cached-ai-gateway-url')
        ApplicationSetting.current_without_cache.update!(ai_gateway_url: 'http://newer-ai-gateway-url')
      end

      it 'saves the instance-level param over the newer saved value' do
        expect { service_result }.to change { ApplicationSetting.current_without_cache.ai_gateway_url }
          .from('http://newer-ai-gateway-url').to('http://cached-ai-gateway-url')
      end
    end

    context 'when only organization-level params are given' do
      let(:params) { { duo_core_features_enabled: true } }

      it 'does not reload the application settings' do
        expect(::Gitlab::CurrentSettings).not_to receive(:reload_current_application_settings)

        expect(service_result).to be_success
      end
    end

    context 'when user is not an admin' do
      let_it_be(:user) { create(:user) }

      it 'returns an error without updating settings' do
        expect { service_result }.to not_change { duo_settings.reload.duo_core_features_enabled }
          .and not_change { application_settings.reload.ai_gateway_url }

        expect(service_result).to be_error
        expect(service_result.message).to eq("Unable to update AI settings")
      end
    end

    context 'when there is no current user' do
      let(:user) { nil }

      it 'returns an error without updating settings' do
        expect { service_result }.to not_change { duo_settings.reload.duo_core_features_enabled }
          .and not_change { application_settings.reload.ai_gateway_url }

        expect(service_result).to be_error
        expect(service_result.message).to eq("Unable to update AI settings")
      end
    end

    context 'when update succeeds' do
      it 'routes instance-level params to ApplicationSetting and organization params to Ai::Setting' do
        application_settings.update!(self_hosted_duo_agent_platform_service_secure: false)

        params.merge!(
          duo_agent_platform_service_url: 'grpc://dap.example.com:50052',
          self_hosted_duo_agent_platform_service_secure: true,
          auto_model_routing_enabled: false,
          amazon_q_role_arn: 'arn:aws:iam::123456789012:role/q'
        )

        expect { service_result }.to change { application_settings.reload.ai_gateway_url }
          .to("http://new-ai-gateway-url")
          .and change { application_settings.reload.ai_gateway_timeout_seconds }.to(100)
          .and change { application_settings.reload.duo_agent_platform_service_url }.to('grpc://dap.example.com:50052')
          .and change { application_settings.reload.self_hosted_duo_agent_platform_service_secure }.to(true)
          .and change { application_settings.reload.auto_model_routing_enabled }.from(nil).to(false)
          .and change { duo_settings.reload.duo_core_features_enabled }.to(true)
          .and change { duo_settings.reload.amazon_q_role_arn }.to('arn:aws:iam::123456789012:role/q')

        expect(service_result).to be_success
        expect(service_result.payload).to eq(duo_settings)
      end

      it 'audits both the organization-scoped and instance-level settings changes' do
        ai_auditor = instance_double(Ai::DuoSettings::ChangesAuditor)
        instance_auditor = instance_double(Ai::DuoSettings::ChangesAuditor)
        allow(Ai::DuoSettings::ChangesAuditor).to receive(:new)
          .with(user, an_instance_of(::Ai::Setting)).and_return(ai_auditor)
        allow(Ai::DuoSettings::ChangesAuditor).to receive(:new)
          .with(user, an_instance_of(::ApplicationSetting)).and_return(instance_auditor)

        expect(ai_auditor).to receive(:execute)
        expect(instance_auditor).to receive(:execute)

        service_result
      end

      context 'with only organization-scoped params' do
        let(:params) { { duo_core_features_enabled: true } }

        it 'does not audit the instance-level settings' do
          ai_auditor = instance_double(Ai::DuoSettings::ChangesAuditor, execute: true)
          allow(Ai::DuoSettings::ChangesAuditor).to receive(:new)
            .with(user, an_instance_of(::Ai::Setting)).and_return(ai_auditor)

          expect(Ai::DuoSettings::ChangesAuditor).not_to receive(:new)
            .with(user, an_instance_of(::ApplicationSetting))

          expect(service_result).to be_success
        end
      end
    end

    context 'when tracking require_sandbox changes' do
      let(:params) { { require_sandbox: true } }

      before do
        duo_settings.update!(require_sandbox: false)
      end

      it 'tracks turning the setting on with value 1' do
        expect { service_result }
          .to trigger_internal_events('require_sandbox_setting_changed')
          .with(user: user, additional_properties: { label: 'instance', value: 1 })
          .and increment_usage_metrics(
            'counts.count_total_require_sandbox_setting_changed_monthly',
            'counts.count_total_require_sandbox_setting_changed_weekly',
            'counts.count_total_require_sandbox_setting_changed_to_on_monthly',
            'counts.count_total_require_sandbox_setting_changed_to_on_weekly'
          )
      end

      context 'when the setting is turned off' do
        let(:params) { { require_sandbox: false } }

        before do
          duo_settings.update!(require_sandbox: true)
        end

        it 'tracks the change with value 0' do
          expect { service_result }
            .to trigger_internal_events('require_sandbox_setting_changed')
            .with(user: user, additional_properties: { label: 'instance', value: 0 })
            .and increment_usage_metrics(
              'counts.count_total_require_sandbox_setting_changed_monthly',
              'counts.count_total_require_sandbox_setting_changed_weekly'
            )
        end
      end

      context 'when the setting is unchanged' do
        let(:params) { { require_sandbox: false } }

        it 'does not track the change' do
          expect { service_result }.not_to trigger_internal_events('require_sandbox_setting_changed')
        end
      end

      context 'when only another setting is updated' do
        let(:params) { { duo_core_features_enabled: true } }

        it 'does not track the change' do
          expect { service_result }.not_to trigger_internal_events('require_sandbox_setting_changed')
        end
      end

      context 'when the update fails validation' do
        let(:params) { { ai_gateway_url: 'invalid-url', require_sandbox: true } }

        it 'does not track the change' do
          expect { service_result }.not_to trigger_internal_events('require_sandbox_setting_changed')
        end
      end
    end

    context 'when tracking auto_model_routing_enabled changes' do
      let(:event) { 'auto_model_routing_setting_changed' }
      let(:params) { { auto_model_routing_enabled: false } }

      it 'tracks turning Auto off when it was never set' do
        expect { service_result }
          .to trigger_internal_events(event)
          .with(user: user, additional_properties: { label: 'instance', property: 'explicit', value: 0 })
          .and increment_usage_metrics(
            'counts.count_total_auto_model_routing_setting_changed_to_off_for_instance_monthly',
            'counts.count_total_auto_model_routing_setting_changed_to_off_for_instance_weekly'
          )
      end

      context 'when Auto is turned on' do
        let(:params) { { auto_model_routing_enabled: true } }

        before do
          application_settings.update!(auto_model_routing_enabled: false)
        end

        it 'tracks the change with value 1' do
          expect { service_result }
            .to trigger_internal_events(event)
            .with(user: user, additional_properties: { label: 'instance', property: 'explicit', value: 1 })
        end
      end

      context 'when the value is unchanged' do
        before do
          application_settings.update!(auto_model_routing_enabled: false)
        end

        it 'does not track the change' do
          expect { service_result }.not_to trigger_internal_events(event)
        end
      end

      context 'when the update fails validation' do
        let(:params) { { ai_gateway_url: 'invalid-url', auto_model_routing_enabled: false } }

        it 'does not track the change' do
          expect { service_result }.not_to trigger_internal_events(event)
        end
      end
    end

    context 'when update fails due to a validation error' do
      let(:params) { { ai_gateway_url: 'invalid-url', duo_core_features_enabled: true } }

      it 'returns an error response with validation messages' do
        expect { service_result }.to not_change { duo_settings.reload.duo_core_features_enabled }
          .and not_change { application_settings.reload.ai_gateway_url }

        expect(service_result).to be_error
        expect(service_result.errors).to match_array(
          ["Ai gateway url Only allowed schemes are http, https"]
        )
      end

      it 'does not call the changes auditor' do
        expect(Ai::DuoSettings::ChangesAuditor).not_to receive(:new)

        service_result
      end
    end

    context 'when only organization settings fail validation' do
      let(:params) { { amazon_q_role_arn: 'a' * 2049 } }

      it 'returns an error response with validation messages' do
        expect { service_result }.to not_change { duo_settings.reload.amazon_q_role_arn }

        expect(service_result).to be_error
        expect(service_result.errors).to match_array(
          ["Amazon q role arn is too long (maximum is 2048 characters)"]
        )
      end
    end

    context 'when update fails due to an unexpected error' do
      let(:error) { StandardError.new("something unexpected") }

      before do
        allow(::Ai::Setting).to receive(:for_organization).and_raise(error)
      end

      it 'returns a generic error response without leaking details' do
        expect(service_result).to be_error
        expect(service_result.message).to eq("Unable to update AI settings")
      end

      it 'tracks the exception in Sentry' do
        expect(Gitlab::ErrorTracking).to receive(:track_exception).with(error)

        service_result
      end
    end
  end
end
