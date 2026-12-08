# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Groups::Settings::IntegrationsController, feature_category: :integrations do
  describe 'audit events' do
    let_it_be(:user) { create(:user) }
    let_it_be(:group) { create(:group, owners: user) }

    let(:path) { group_settings_integration_path(group, 'asana') }

    before do
      sign_in(user)
    end

    def expect_audit(action)
      expect(::Gitlab::Audit::Auditor).to receive(:audit)
        .with(a_hash_including(name: "integration_#{action}", author: user, scope: group))
    end

    describe 'PUT #update' do
      let(:params) { { integration: { active: true, api_key: 'asana-key' } } }

      it 'audits the creation' do
        expect_audit(:created)

        put path, params: params

        expect(group.integrations.sole).to be_a(::Integrations::Asana)
      end

      context 'when the integration exists' do
        let_it_be_with_reload(:integration) { create(:asana_integration, :group, group: group) }

        it 'audits the update' do
          expect_audit(:updated)

          put path, params: params
        end

        context 'when the update fails' do
          let_it_be(:integration) { create(:emails_on_push_integration, :group, group: group, project: nil) }

          it 'does not audit' do
            expect(::Gitlab::Audit::Auditor).not_to receive(:audit)

            put group_settings_integration_path(group, 'emails_on_push'),
              params: { integration: { active: true, recipients: '' } }

            expect(integration.reload.recipients).to be_present
          end
        end
      end
    end

    describe 'POST #reset' do
      let_it_be_with_reload(:integration) { create(:asana_integration, :group, group: group) }

      it 'audits the deletion' do
        expect_audit(:deleted)

        post reset_group_settings_integration_path(group, 'asana')

        expect(response).to have_gitlab_http_status(:ok)
        expect(group.integrations).to be_empty
      end

      context 'when the integration was never saved' do
        it 'does not audit' do
          expect(::Gitlab::Audit::Auditor).not_to receive(:audit)

          post reset_group_settings_integration_path(group, 'jira')

          expect(response).to have_gitlab_http_status(:ok)
        end
      end
    end
  end

  describe 'Workday integration', :saas_workday_group_integration, feature_category: :value_stream_management do
    let_it_be(:owner) { create(:user) }
    let_it_be(:group) { create(:group, owners: [owner]) }
    let_it_be(:subgroup) { create(:group, parent: group) }
    let_it_be(:project) { create(:project, group: subgroup) }

    let(:params) do
      {
        integration: {
          active: true,
          people_report_url: 'https://workday.example.com/people',
          workforce_units_report_url: 'https://workday.example.com/units',
          token_url: 'https://workday.example.com/token',
          client_id: 'client-id',
          client_secret: 'client-secret',
          refresh_token: 'refresh-token'
        }
      }
    end

    before do
      stub_licensed_features(workforce_hierarchies: true)
      sign_in(owner)
    end

    shared_examples 'hidden Workday integration' do
      it 'does not list the integration' do
        get group_settings_integrations_path(target_group)

        expect(response).to have_gitlab_http_status(:ok)
        expect(response.body).not_to include('Workday')
      end

      it 'does not show the settings form' do
        get edit_group_settings_integration_path(target_group, 'workday')

        expect(response).to have_gitlab_http_status(:not_found)
      end

      it 'does not save the settings' do
        expect { put group_settings_integration_path(target_group, 'workday'), params: params }
          .not_to change { Integrations::Workday.count }

        expect(response).to have_gitlab_http_status(:not_found)
      end

      it 'does not reset the settings' do
        post reset_group_settings_integration_path(target_group, 'workday')

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end

    describe 'on a top-level group' do
      it 'lists the integration' do
        get group_settings_integrations_path(group)

        expect(response).to have_gitlab_http_status(:ok)
        expect(response.body).to include('Workday')
      end

      it 'shows the settings form' do
        get edit_group_settings_integration_path(group, 'workday')

        expect(response).to have_gitlab_http_status(:ok)
      end

      it 'creates the integration without copying it to subgroups or projects', :sidekiq_inline, :aggregate_failures do
        allow(Workforce::SyncHierarchiesWorker).to receive(:perform_async)
        expect(::Gitlab::Audit::Auditor).to receive(:audit)
          .with(a_hash_including(
            name: 'integration_created', author: owner, scope: group, message: 'Workday integration was created'
          ))

        expect { put group_settings_integration_path(group, 'workday'), params: params }
          .to change { Integrations::Workday.count }.by(1)

        expect(group.integrations.sole).to have_attributes(client_id: 'client-id', client_secret: 'client-secret')
        expect(subgroup.integrations).to be_empty
        expect(project.integrations).to be_empty
      end

      it 'starts a sync of the tenant' do
        expect(Workforce::SyncHierarchiesWorker).to receive(:perform_async).with(kind_of(Integer))

        put group_settings_integration_path(group, 'workday'), params: params
      end

      it 'does not write the secrets to the logs', :aggregate_failures do
        levels = %i[debug info warn error]

        [Gitlab::IntegrationsLogger, Gitlab::AppLogger, Gitlab::AuditJsonLogger].each do |logger|
          levels.each do |level|
            allow(logger).to receive(level).and_wrap_original do |original, *args, **kwargs, &block|
              expect(args.to_s + kwargs.to_s).not_to include('client-secret', 'refresh-token')

              original.call(*args, **kwargs, &block)
            end
          end
        end

        put group_settings_integration_path(group, 'workday'), params: params

        expect(Integrations::Workday.count).to eq(1)
      end

      context 'when the integration exists' do
        let_it_be_with_reload(:integration) { create(:workday_integration, group: group) }

        it 'records an audit event on update' do
          expect(::Gitlab::Audit::Auditor).to receive(:audit)
            .with(a_hash_including(name: 'integration_updated', author: owner, scope: group))

          put group_settings_integration_path(group, 'workday'), params: { integration: { client_id: 'other' } }

          expect(integration.reload.client_id).to eq('other')
        end

        it 'does not record an audit event when the update fails' do
          expect(::Gitlab::Audit::Auditor).not_to receive(:audit)

          put group_settings_integration_path(group, 'workday'), params: { integration: { client_id: '' } }

          expect(integration.reload.client_id).to eq('workday-client-id')
        end

        it 'keeps the workforce hierarchy when the integration is deactivated', :aggregate_failures do
          hierarchy = create(:workforce_hierarchy, group: group, integration: integration)
          membership = create(:workforce_unit_membership, unit: create(:workforce_unit, hierarchy: hierarchy))
          defect = create(:workforce_sync_defect, hierarchy: hierarchy)

          put group_settings_integration_path(group, 'workday'), params: { integration: { active: false } }

          expect(integration.reload.active).to be(false)
          expect(Workforce::Hierarchy.where(id: hierarchy.id)).to exist
          expect(Workforce::Person.where(id: membership.workforce_person_id)).to exist
          expect(Workforce::Unit.where(id: membership.workforce_unit_id)).to exist
          expect(Workforce::UnitMembership.where(id: membership.id)).to exist
          expect(Workforce::SyncDefect.where(id: defect.id)).to exist
        end

        it 'records an audit event on delete', :aggregate_failures do
          expect(::Gitlab::Audit::Auditor).to receive(:audit)
            .with(a_hash_including(name: 'integration_deleted', author: owner, scope: group))

          expect { post reset_group_settings_integration_path(group, 'workday') }
            .to change { Integrations::Workday.count }.by(-1)
        end

        it 'does not mention inheriting projects in the reset message' do
          post reset_group_settings_integration_path(group, 'workday')

          expect(flash[:notice]).to eq(s_('Integrations|This integration was reset.'))
        end

        it 'deletes the workforce hierarchy of the group before the integration', :aggregate_failures do
          hierarchy = create(:workforce_hierarchy, group: group, integration: integration)
          person = create(:workforce_person, hierarchy: hierarchy)

          expect_next_found_instance_of(Integrations::Workday) do |workday|
            expect(workday).to receive(:delete_workforce_hierarchy).ordered.and_call_original
            expect(workday).to receive(:destroy!).ordered.and_call_original
          end

          post reset_group_settings_integration_path(group, 'workday')

          expect(Workforce::Hierarchy.where(id: hierarchy.id)).to be_empty
          expect(Workforce::Person.where(id: person.id)).to be_empty
        end

        it 'keeps the workforce hierarchy when the reset is rejected', :aggregate_failures do
          hierarchy = create(:workforce_hierarchy, group: group, integration: integration)

          allow_next_found_instance_of(Integrations::Workday) do |workday|
            allow(workday).to receive(:manual_activation?).and_return(false)
          end

          post reset_group_settings_integration_path(group, 'workday')

          expect(response).to have_gitlab_http_status(:unprocessable_entity)
          expect(Workforce::Hierarchy.where(id: hierarchy.id)).to exist
        end

        describe 'connection test' do
          let(:test_path) { test_group_settings_integration_path(group, 'workday') }
          let(:units_body) { fixture_file('workforce/workday/workforce_units_report.json', dir: 'ee') }

          before do
            stub_request(:post, integration.token_url)
              .with(basic_auth: [integration.client_id, integration.client_secret])
              .to_return(status: 200, body: { access_token: 'access-token' }.to_json)
            stub_request(:get, integration.people_report_url)
              .to_return(status: 200, body: fixture_file('workforce/workday/people_report.json', dir: 'ee'))
            stub_request(:get, integration.workforce_units_report_url).to_return(status: 200, body: units_body)
          end

          it 'succeeds with the saved secrets when the form leaves them blank', :aggregate_failures do
            put test_path, params: { integration: { client_secret: '', refresh_token: '' } }

            expect(response).to have_gitlab_http_status(:ok)
            expect(json_response).to eq({})
          end

          it 'tests the values of the form without saving them', :aggregate_failures do
            stub_request(:post, integration.token_url).with(basic_auth: %w[workday-client-id typed-secret])
              .to_return(status: 401)

            put test_path, params: { integration: { client_secret: 'typed-secret' } }

            expect(json_response).to include(
              'error' => true,
              'service_response' => 'Workday rejected the client ID, client secret, or refresh token.'
            )
            expect(integration.reload.client_secret).to eq('workday-client-secret')
          end

          context 'when a report is missing a column' do
            let(:units_body) { { Report_Entry: [{ Org_ID: 'A', Org_Name: 'A', Superior_Org_ID: 'B' }] }.to_json }

            it 'names the column and the report' do
              put test_path, params: { integration: { client_id: integration.client_id } }

              expect(json_response).to include(
                'error' => true,
                'service_response' => 'The workforce units report is missing these columns: Manager_ID.'
              )
            end
          end

          it 'does not send the secrets to a URL that is not HTTPS when the integration is inactive',
            :aggregate_failures do
            plain_http = stub_request(:post, 'http://workday.example.com/token')

            put test_path, params: { integration: { active: false, token_url: 'http://workday.example.com/token',
                                                    client_secret: 'typed-secret', refresh_token: 'typed-token' } }

            expect(json_response).to include(
              'error' => true, 'service_response' => 'Token url is blocked: Only allowed schemes are https'
            )
            expect(plain_http).not_to have_been_requested
          end

          it 'does not send the saved secrets to a changed URL', :aggregate_failures do
            other_host = stub_request(:any, %r{other\.example\.com})

            put test_path, params: { integration: { token_url: 'https://other.example.com/token' } }

            expect(json_response).to include('error' => true)
            expect(other_host).not_to have_been_requested
          end

          context 'when the feature flag is disabled' do
            before do
              stub_feature_flags(workday_integration: false)
            end

            it 'is not found' do
              put test_path, params: { integration: { client_id: integration.client_id } }

              expect(response).to have_gitlab_http_status(:not_found)
            end
          end
        end

        it 'does not return the secrets in the form', :aggregate_failures do
          get edit_group_settings_integration_path(group, 'workday')

          expect(response.body).not_to include('workday-client-secret', 'workday-refresh-token')
        end
      end

      context 'when the feature flag is disabled' do
        before do
          stub_feature_flags(workday_integration: false)
        end

        it_behaves_like 'hidden Workday integration' do
          let(:target_group) { group }
        end
      end

      context 'when the licensed feature is not available' do
        before do
          stub_licensed_features(workforce_hierarchies: false)
        end

        it_behaves_like 'hidden Workday integration' do
          let(:target_group) { group }
        end
      end

      context 'when not on GitLab.com' do
        before do
          stub_saas_features(workday_group_integration: false)
        end

        it_behaves_like 'hidden Workday integration' do
          let(:target_group) { group }
        end
      end
    end

    describe 'on a subgroup' do
      it_behaves_like 'hidden Workday integration' do
        let(:target_group) { subgroup }
      end
    end

    describe 'on a project' do
      it 'does not list the integration' do
        get project_settings_integrations_path(project)

        expect(response).to have_gitlab_http_status(:ok)
        expect(response.body).not_to include('Workday')
      end

      it 'does not show the settings form' do
        get edit_project_settings_integration_path(project, 'workday')

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end
  end
end
