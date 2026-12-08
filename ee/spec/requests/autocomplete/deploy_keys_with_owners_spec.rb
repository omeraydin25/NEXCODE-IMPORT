# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'GET /-/autocomplete/deploy_keys_with_owners', feature_category: :continuous_delivery do
  let_it_be(:group, freeze: false) { create(:group) }
  let_it_be(:project, freeze: false) { create(:project, :private, group: group) }
  let_it_be(:deploy_key) { create(:deploy_keys_project, :write_access, project: project).deploy_key }
  let_it_be(:user, freeze: false) { create(:user) }
  let_it_be(:member, freeze: false) { create(:project_member, :guest, user: user, project: project) }

  subject(:request) do
    get autocomplete_deploy_keys_with_owners_path(format: :json), params: { project_id: project.id }
  end

  before do
    stub_licensed_features(custom_roles: true)
    sign_in(user)
  end

  context 'when the user has no custom role' do
    it 'returns forbidden' do
      request

      expect(response).to have_gitlab_http_status(:forbidden)
    end
  end

  context 'when the user has a custom role with admin_protected_branch' do
    before_all do
      create(:member_role, :guest, admin_protected_branch: true, namespace: group, members: [member])
    end

    it 'returns the deploy keys with write access' do
      request

      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response.pluck('id')).to contain_exactly(deploy_key.id)
    end
  end
end
