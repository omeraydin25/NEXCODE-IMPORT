# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Projects::VariablesController, feature_category: :pipeline_composition do
  let_it_be(:project) { create(:project) }
  let_it_be(:user) { create(:user) }

  before_all do
    project.add_maintainer(user)
  end

  before do
    sign_in(user)
  end

  describe 'GET /:namespace_id/:project_id/-/variables' do
    let!(:variable) { create(:ci_variable, project: project) }

    subject(:get_variables) do
      get project_variables_path(project, format: :json)
    end

    include_examples 'GET #show lists all variables'
  end

  describe 'PATCH /:namespace_id/:project_id/-/variables' do
    let!(:variable) { create(:ci_variable, project: project) }
    let(:owner) { project }

    subject(:update_variables) do
      patch project_variables_path(project, format: :json), params: { variables_attributes: variables_attributes }
    end

    include_examples 'PATCH #update updates variables'
    it_behaves_like 'PATCH #update enforces the value size limit'

    context 'with environment scope' do
      let!(:variable) { create(:ci_variable, project: project, environment_scope: 'custom_scope') }

      let(:variable_attributes) do
        { id: variable.id,
          key: variable.key,
          value: variable.value,
          protected: variable.protected?.to_s,
          environment_scope: variable.environment_scope }
      end

      let(:new_variable_attributes) do
        { key: 'new_key',
          value: 'dummy_value',
          protected: 'false',
          environment_scope: 'new_scope' }
      end

      context 'with same key and different environment scope' do
        let(:variables_attributes) do
          [
            variable_attributes,
            new_variable_attributes.merge(key: variable.key)
          ]
        end

        it 'does not update the existing variable' do
          expect { update_variables }.not_to change { variable.reload.value }
        end

        it 'creates the new variable' do
          expect { update_variables }.to change { owner.variables.count }.by(1)
        end

        it 'returns a successful response including all variables' do
          update_variables

          expect(response).to have_gitlab_http_status(:ok)
          expect(response).to match_response_schema('variables')
        end
      end

      context 'with same key and same environment scope' do
        let(:variables_attributes) do
          [
            variable_attributes,
            new_variable_attributes.merge(key: variable.key, environment_scope: variable.environment_scope)
          ]
        end

        it 'does not update the existing variable' do
          expect { update_variables }.not_to change { variable.reload.value }
        end

        it 'does not create the new variable' do
          expect { update_variables }.not_to change { owner.variables.count }
        end

        it 'returns a bad request response' do
          update_variables

          expect(response).to have_gitlab_http_status(:bad_request)
        end
      end
    end
  end
end
