# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Groups::VariablesController, feature_category: :pipeline_composition do
  include ExternalAuthorizationServiceHelpers

  let_it_be(:group) { create(:group) }
  let_it_be(:user) { create(:user) }
  let_it_be(:variable) { create(:ci_group_variable, group: group) }

  let(:access_level) { :owner }

  before do
    sign_in(user)
    group.add_member(user, access_level)
  end

  describe 'GET /groups/:group_id/-/variables' do
    subject(:get_variables) do
      get group_variables_path(group, format: :json)
    end

    include_examples 'GET #show lists all variables'

    context 'when the user is a maintainer' do
      let(:access_level) { :maintainer }

      it 'returns not found response' do
        get_variables

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end
  end

  describe 'PATCH /groups/:group_id/-/variables' do
    let(:owner) { group }

    subject(:update_variables) do
      patch group_variables_path(group, format: :json), params: { variables_attributes: variables_attributes }
    end

    include_examples 'PATCH #update updates variables'
    it_behaves_like 'PATCH #update enforces the value size limit'

    context 'when the user is a maintainer' do
      let(:access_level) { :maintainer }
      let(:variables_attributes) do
        [{ id: variable.id, key: 'new_key' }]
      end

      it 'returns not found response' do
        update_variables

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end
  end

  context 'with external authorization enabled' do
    before do
      enable_external_authorization_service_check
    end

    describe 'GET /groups/:group_id/-/variables' do
      it 'is successful' do
        get group_variables_path(group, format: :json)

        expect(response).to have_gitlab_http_status(:ok)
      end
    end

    describe 'PATCH /groups/:group_id/-/variables' do
      it 'is successful' do
        patch group_variables_path(group, format: :json),
          params: { variables_attributes: [{ id: variable.id, key: 'hello' }] }

        expect(response).to have_gitlab_http_status(:ok)
      end
    end
  end
end
