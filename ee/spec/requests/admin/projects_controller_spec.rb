# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Admin::ProjectsController, :geo, :enable_admin_mode, feature_category: :groups_and_projects do
  let_it_be(:admin) { create(:admin) }

  before do
    sign_in(admin)
  end

  describe 'GET /admin/projects' do
    subject(:get_index) { get admin_projects_path }

    it_behaves_like 'pushes saas feature in request', :group_project_permanent_deletion_confirmation
    it_behaves_like 'pushes dedicated feature in request', :group_project_permanent_deletion_confirmation
  end

  describe 'GET /admin/projects/:namespace_id/:id' do
    let_it_be(:project) { create(:project) }
    let(:readonly_message) do
      'You may be able to make a limited amount of changes ' \
        'or perform a limited amount of actions on this page'
    end

    subject(:get_show) { get admin_namespace_project_path(namespace_id: project.namespace.path, id: project.path) }

    context 'for Geo' do
      include EE::GeoHelpers

      let_it_be(:primary) { create(:geo_node, :primary) }
      let_it_be(:secondary) { create(:geo_node, :secondary) }

      context 'when Geo is enabled' do
        context 'on a primary site' do
          before do
            stub_current_geo_node(primary)
          end

          it 'does not display a different read-only message' do
            get_show

            expect(response).to have_gitlab_http_status(:ok)

            expect(response.body).not_to match(readonly_message)
            expect(response.body).not_to include(primary.url)
          end
        end

        context 'on a secondary site' do
          before do
            stub_current_geo_node(secondary)
          end

          it 'displays a different read-only message based on skip_readonly_message' do
            get_show

            expect(response.body).to match(readonly_message)
            expect(response.body).to include(primary.url)
          end
        end
      end

      context 'without Geo enabled' do
        it 'does not display a different read-only message' do
          get_show

          expect(response).to have_gitlab_http_status(:ok)

          expect(response.body).not_to match(readonly_message)
          expect(response.body).not_to include(primary.url)
        end
      end
    end
  end
end
