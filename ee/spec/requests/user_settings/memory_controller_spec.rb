# frozen_string_literal: true

require 'spec_helper'

RSpec.describe UserSettings::MemoryController, feature_category: :duo_agent_platform do
  let_it_be(:user) { create(:user, :with_namespace) }
  let_it_be(:group) { create(:group).tap { |g| g.add_developer(user) } }

  describe 'GET /-/user_settings/memory' do
    subject(:request) { get user_settings_memory_path }

    context 'when the user is signed in' do
      before do
        sign_in(user)
        allow(::Ai::UserMemory::SettingsPage).to receive(:available_for?).with(user).and_return(available)
      end

      context 'when the Memory page is available to the user' do
        let(:available) { true }

        it 'renders the heading, the Beta badge and the Vue mount point', :aggregate_failures do
          request

          expect(response).to have_gitlab_http_status(:ok)
          expect(response.body).to include(
            'Memory', 'Beta', 'separate memory for each top-level group', 'id="js-user-memory-app"',
            "data-max-length=\"#{Ai::UserMemoryable::MAX_CONTENT_LENGTH}\""
          )
        end

        it 'does not render the search settings bar' do
          request

          expect(response.body).not_to include('js-search-settings-app')
        end

        context 'when on GitLab.com' do
          before do
            stub_saas_features(gitlab_com_subscriptions: true)
          end

          it 'enables the group selector and resolves the default group', :aggregate_failures do
            request

            expect(response.body).to include('data-show-group-selector="true"')
            expect(response.body).to include("data-default-group-id=\"#{group.to_global_id}\"")
            expect(response.body).not_to include('data-organization-id')
          end
        end

        context 'when not on GitLab.com', :with_current_organization do
          shared_examples 'shows that memory is not available' do
            it 'renders an empty state instead of the app', :aggregate_failures do
              request

              expect(response).to have_gitlab_http_status(:ok)
              expect(response.body).to include("Memory isn&#39;t available in this organization")
              expect(response.body).not_to include('id="js-user-memory-app"')
            end
          end

          before do
            stub_saas_features(gitlab_com_subscriptions: false)
          end

          context 'when the user is a member of the organization' do
            before do
              current_organization.organization_users.find_or_create_by!(user: user)
            end

            it 'disables the group selector and scopes memory to the organization', :aggregate_failures do
              request

              expect(response.body).to include('data-show-group-selector="false"')
              expect(response.body).not_to include('data-default-group-id')
              expect(response.body).to include("data-organization-id=\"#{current_organization.to_global_id}\"")
            end
          end

          context 'when the user is not a member of the organization' do
            before do
              Organizations::OrganizationUser.where(organization: current_organization, user: user).delete_all
            end

            it_behaves_like 'shows that memory is not available'
          end

          context 'when no organization is set' do
            before do
              allow(Current).to receive(:organization).and_return(nil)
            end

            it_behaves_like 'shows that memory is not available'
          end
        end
      end

      context 'when the Memory page is not available to the user' do
        let(:available) { false }

        it 'returns 404' do
          request

          expect(response).to have_gitlab_http_status(:not_found)
        end
      end
    end

    context 'when the user is not signed in' do
      it 'redirects to the sign-in page' do
        request

        expect(response).to redirect_to(new_user_session_path)
      end
    end
  end
end
