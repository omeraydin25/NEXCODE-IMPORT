# frozen_string_literal: true

require 'spec_helper'

RSpec.describe UsersController, feature_category: :user_profile do
  let_it_be(:user, freeze: false) { create(:user) }
  let_it_be(:another_user) { create(:user) }

  before do
    sign_in user
    stub_licensed_features(group_project_templates: true)
  end

  describe 'GET /users/:username/available_project_templates', feature_category: :source_code_management do
    context 'when a user requests templates for themselves' do
      it 'responds successfully' do
        get user_available_project_templates_path(user.username), xhr: true

        expect(response).to have_gitlab_http_status(:ok)
        expect(response.media_type).to eq 'text/html'
      end
    end

    context 'when there are more templates than fit on one page' do
      let_it_be(:group) { create(:group) }
      # Names are pinned because templates are sorted by name.
      let_it_be(:templates) do
        (1..3).map { |n| create(:project, :public, namespace: group, name: "Template #{n}") }
      end

      let(:page_html) { Nokogiri::HTML(response.body) }
      let(:template_ids) do
        page_html.css('input[name="project[template_project_id]"]').map { |input| input['value'].to_i }
      end

      before do
        stub_ee_application_setting(custom_project_templates_group_id: group.id)
        stub_licensed_features(custom_project_templates: true)
        allow(Kaminari.config).to receive(:default_per_page).and_return(2)
      end

      it 'renders the first page with a link to the next one', :aggregate_failures do
        get user_available_project_templates_path(user.username), xhr: true

        expect(template_ids).to eq(templates.first(2).map(&:id))
        expect(page_html.at_css('[data-testid="kaminari-pagination-next"][href*="page=2"]')).to be_present
      end

      it 'renders the remaining templates on the next page' do
        get user_available_project_templates_path(user.username, page: 2), xhr: true

        expect(template_ids).to eq([templates.last.id])
      end
    end

    context 'when a user requests templates for another user' do
      it 'responds with not found error' do
        get user_available_project_templates_path(another_user.username), xhr: true

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end
  end

  describe '#available_group_templates' do
    let_it_be(:group) { create(:group) }
    let_it_be(:template_subgroup) { create(:group, parent: group) }
    let_it_be(:template_project) { create(:project, group: template_subgroup) }

    before_all do
      create(:namespace_template_setting, namespace: group, custom_project_templates_group_id: template_subgroup.id)
      group.add_maintainer(user)
    end

    context 'when a user requests templates for themselves' do
      it 'responds successfully' do
        get user_available_group_templates_path(user.username), xhr: true

        expect(response).to have_gitlab_http_status(:ok)
        expect(response.media_type).to eq 'text/html'
      end
    end

    context 'when a user requests templates for another user' do
      it 'responds with not found error' do
        get user_available_group_templates_path(another_user.username), xhr: true

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end

    it 'returns templates scoped to the specified group' do
      get user_available_group_templates_path(user.username, group_id: group.id)

      expect(response).to have_gitlab_http_status(:ok)
      expect(response.body).to include(template_project.name)
    end

    it 'avoids N+1 queries when adding more template projects' do
      control = ActiveRecord::QueryRecorder.new do
        get user_available_group_templates_path(user.username, group_id: group.id)
      end

      create(:project, group: template_subgroup)

      expect do
        get user_available_group_templates_path(user.username, group_id: group.id)
      end.not_to exceed_query_limit(control)
    end

    context 'when paginating' do
      let_it_be(:template_project2) { create(:project, group: template_subgroup) }

      before do
        allow(Kaminari.config).to receive(:default_per_page).and_return(1)
      end

      it 'shows the first page of the pagination' do
        get user_available_group_templates_path(user.username, group_id: group.id)

        expect(response).to have_gitlab_http_status(:ok)
        expect(response.body).to include(template_project.name)
        expect(response.body).not_to include(template_project2.name)
      end

      it 'shows the remaining templates on the next page' do
        get user_available_group_templates_path(user.username, group_id: group.id, page: 2)

        expect(response).to have_gitlab_http_status(:ok)
        expect(response.body).to include(template_project2.name)
        expect(response.body).not_to include(template_project.name)
      end
    end

    it 'returns no templates when group_id is not provided' do
      get user_available_group_templates_path(user.username)

      expect(response).to have_gitlab_http_status(:ok)
      expect(response.body).not_to include(template_project.name)
    end
  end

  describe 'Rebased 2026 promo' do
    before do
      stub_saas_features(rebased_2026_promo: true)
    end

    it 'renders the promo mount point on the signed-in user profile' do
      get user_path(user.username)

      expect(response.body).to include('id="js-rebased-promo"')
    end

    it 'does not render the promo mount point on another user profile' do
      get user_path(another_user.username)

      expect(response.body).not_to include('id="js-rebased-promo"')
    end
  end
end
