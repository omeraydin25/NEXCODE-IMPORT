# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Admin::DashboardController, feature_category: :not_owned do # rubocop:disable RSpec/FeatureCategory -- Controller already marked not_owned
  let_it_be(:admin) { create(:admin) }
  let_it_be(:organization_owner) { create(:organization_owner).user }
  let_it_be(:regular_user) { create(:user) }

  describe 'GET /admin' do
    context 'when user is an instance admin' do
      before do
        sign_in(admin)
      end

      context 'when admin mode is enabled', :enable_admin_mode do
        it 'renders the instance admin dashboard' do
          get admin_root_path

          expect(response).to have_gitlab_http_status(:ok)
          expect(response.body).to include(_('Dashboard'))
        end

        it 'renders Redis versions' do
          get admin_root_path

          # specs are run against both Redis and Redis Cluster instances.
          expect(response.body).to include(Gitlab::Redis::SharedState.version)
        end

        context 'with inactive Redis instances' do
          it 'only includes active Redis instances' do
            allow(Gitlab::Redis::ActionCable).to receive(:active?).and_return(false)
            expect(Gitlab::Redis::ActionCable).not_to receive(:version)

            get admin_root_path

            expect(response).to have_gitlab_http_status(:ok)
          end
        end

        context 'with pending_delete projects' do
          it 'does not retrieve projects that are pending deletion' do
            project = create(:project)
            pending_delete_project = create(:project, pending_delete: true)

            get admin_root_path

            expect(response.body).to include(project.name)
            expect(response.body).not_to include(pending_delete_project.name)
          end
        end

        describe 'GitLab KAS', feature_category: :deployment_management do
          before do
            allow(Gitlab::Kas).to receive(:enabled?).and_return(enabled)
          end

          context 'with kas enabled' do
            let(:enabled) { true }

            before do
              server_info = Gitlab::Agent::ServerInfo::ServerInfo.new(version: '17.5.0', git_ref: 'v17.5.0')

              allow_next_instance_of(Gitlab::Kas::Client) do |instance|
                allow(instance).to receive(:get_server_info).and_return(server_info)
              end
            end

            it 'retrieves and displays kas version' do
              get admin_root_path

              expect(response.body).to include('GitLab KAS', '17.5.0')
            end
          end

          context 'with kas disabled' do
            let(:enabled) { false }

            it 'does not retrieve kas source' do
              get admin_root_path

              expect(response.body).not_to include('GitLab KAS')
            end
          end
        end
      end

      context 'when admin mode is not enabled' do
        it 'redirects to admin mode login' do
          get admin_root_path

          expect(response).to redirect_to(new_admin_session_path)
        end
      end
    end

    context 'when user is an organization owner' do
      before do
        sign_in(organization_owner)
      end

      it 'denies access' do
        get admin_root_path

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end

    context 'when user is a regular user' do
      before do
        sign_in(regular_user)
      end

      it 'denies access' do
        get admin_root_path

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end

    context 'when user is not authenticated' do
      it 'returns not found' do
        get admin_root_path

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end
  end
end
