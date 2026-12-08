# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Admin::Ci::VariablesController, feature_category: :pipeline_composition do
  let_it_be(:variable) { create(:ci_instance_variable) }

  before do
    sign_in(user)
  end

  describe 'GET /admin/ci/variables' do
    subject(:get_variables) do
      get admin_ci_variables_path(format: :json)
    end

    context 'when signed in as admin', :enable_admin_mode do
      let(:user) { create(:admin) }

      include_examples 'GET #show lists all variables'
    end

    context 'when signed in as regular user' do
      let(:user) { create(:user) }

      it 'returns 404' do
        get_variables

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end
  end

  describe 'PATCH /admin/ci/variables' do
    subject(:update_variables) do
      patch admin_ci_variables_path(format: :json), params: { variables_attributes: variables_attributes }
    end

    context 'when signed in as admin', :enable_admin_mode do
      let(:user) { create(:admin) }

      include_examples 'PATCH #update updates variables' do
        let(:variables_scope) { Ci::InstanceVariable.all }
        let(:file_variables_scope) { variables_scope.file }
      end
    end

    context 'when signed in as regular user' do
      let(:user) { create(:user) }

      let(:variables_attributes) do
        [{
          id: variable.id,
          key: variable.key,
          secret_value: 'new value'
        }]
      end

      it 'returns 404' do
        update_variables

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end
  end
end
