# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Projects::Settings::IntegrationsController, feature_category: :integrations do
  describe 'audit events' do
    let_it_be(:user) { create(:user) }
    let_it_be(:project) { create(:project, maintainers: user) }

    let(:path) { project_settings_integration_path(project, 'asana') }
    let(:params) { { integration: { active: true, api_key: 'asana-key' } } }

    before do
      sign_in(user)
    end

    def expect_audit(action)
      expect(::Gitlab::Audit::Auditor).to receive(:audit)
        .with(a_hash_including(name: "integration_#{action}", author: user, scope: project))
    end

    it 'audits the creation' do
      expect_audit(:created)

      put path, params: params

      expect(project.integrations.sole).to be_a(::Integrations::Asana)
    end

    context 'when the integration exists' do
      let_it_be_with_reload(:integration) { create(:asana_integration, project: project) }

      it 'audits the update' do
        expect_audit(:updated)

        put path, params: params
      end

      context 'when the update fails' do
        let_it_be(:integration) { create(:emails_on_push_integration, project: project) }

        it 'does not audit' do
          expect(::Gitlab::Audit::Auditor).not_to receive(:audit)

          put project_settings_integration_path(project, 'emails_on_push'),
            params: { integration: { active: true, recipients: '' } }

          expect(integration.reload.recipients).to be_present
        end
      end
    end
  end
end
