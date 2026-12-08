# frozen_string_literal: true

require "spec_helper"

RSpec.describe Subscriptions::Security::PolicyProjectCreated, feature_category: :security_policy_management do
  include GraphqlHelpers
  include ::Graphql::Subscriptions::Security::PolicyProjectCreated::Helper

  let_it_be(:project) { create(:project) }
  let_it_be(:security_policy_project) { create(:project) }
  let_it_be(:user) { create(:user) }

  let(:current_user) { nil }
  let(:container) { project }
  let(:subscribe) { security_policy_project_created_subscription(container, current_user) }
  let(:status) { :success }
  let(:errors) { [] }

  let(:security_policy_project_created) do
    graphql_dig_at(graphql_data(response[:result]), :securityPolicyProjectCreated)
  end

  before_all do
    project.add_owner(user)
  end

  before do
    stub_licensed_features(security_orchestration_policies: true)

    stub_const('GitlabSchema', Graphql::Subscriptions::ActionCable::MockGitlabSchema)
    Graphql::Subscriptions::ActionCable::MockActionCable.clear_mocks
  end

  subject(:response) do
    subscription_response do
      GraphqlTriggers.security_policy_project_created(container, status, security_policy_project, errors)
    end
  end

  context 'when user is unauthorized' do
    it 'does not receive any data' do
      expect(response).to be_nil
    end
  end

  context 'when user is authorized' do
    let(:current_user) { user }

    it 'does not receive the security policy project' do
      created_response = security_policy_project_created

      expect(created_response['project']).to be_nil
      expect(created_response['errors']).to eq([])
      expect(created_response['errorMessage']).to be_nil
      expect(created_response['status']).to eq('SUCCESS')
    end

    context 'and user has access to the security policy project' do
      before_all do
        security_policy_project.add_owner(user)
      end

      it 'receives the security policy project' do
        created_response = security_policy_project_created

        expect(created_response['project']['name']).to eq(security_policy_project.name)
        expect(created_response['errors']).to eq([])
        expect(created_response['errorMessage']).to be_nil
        expect(created_response['status']).to eq('SUCCESS')
      end

      context 'and there is an error' do
        let_it_be(:security_policy_project) { nil }

        let(:errors) { ['Error'] }
        let(:status) { :error }

        it 'receives the error message' do
          created_response = security_policy_project_created

          expect(created_response['project']).to be_nil
          expect(created_response['errors']).to contain_exactly('Error')
          expect(created_response['errorMessage']).to eq('Error')
          expect(created_response['status']).to eq('ERROR')
        end
      end
    end
  end

  context 'when authenticated with a granular personal access token' do
    let(:current_user) { user }
    let(:boundary_object) { container }
    let(:additional_scopes) { [] }
    let(:access_token) do
      create(:granular_pat, user: user, boundary: ::Authz::Boundary.for(boundary_object), permissions: permissions,
        additional_scopes: additional_scopes)
    end

    let(:subscribe) do
      security_policy_project_created_subscription(container, current_user, access_token: access_token)
    end

    context 'with read_security_policy on the project' do
      let(:permissions) { :read_security_policy }

      it 'receives the status' do
        expect(security_policy_project_created).to include('status' => 'SUCCESS', 'errors' => [], 'project' => nil)
      end

      context 'when the user can read the security policy project' do
        before_all do
          security_policy_project.add_owner(user)
        end

        it 'does not receive the security policy project' do
          expect(security_policy_project_created).to include('status' => 'SUCCESS', 'project' => nil)
        end

        context 'with read_project on the security policy project' do
          let(:additional_scopes) do
            [{ boundary: ::Authz::Boundary.for(security_policy_project), permissions: :read_project }]
          end

          it 'receives the security policy project' do
            expect(security_policy_project_created['project']).to eq('name' => security_policy_project.name)
          end
        end
      end
    end

    context 'with read_security_policy on another project' do
      let(:permissions) { :read_security_policy }
      let(:boundary_object) { security_policy_project }

      it 'does not receive any data' do
        expect(response).to be_nil
      end
    end

    context 'without read_security_policy' do
      let(:permissions) { [:read_project, :update_security_policy] }

      it 'does not receive any data' do
        expect(response).to be_nil
      end
    end

    context 'when the container is a group' do
      let_it_be(:group) { create(:group, owners: user) }

      let(:container) { group }

      context 'with read_security_policy on the group' do
        let(:permissions) { :read_security_policy }

        it 'receives the status' do
          expect(security_policy_project_created).to include('status' => 'SUCCESS', 'errors' => [])
        end
      end

      context 'without read_security_policy' do
        let(:permissions) { [:read_group, :update_security_policy] }

        it 'does not receive any data' do
          expect(response).to be_nil
        end
      end
    end
  end
end
