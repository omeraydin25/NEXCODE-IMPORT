# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'deleting admin member role', :enable_admin_mode, feature_category: :system_access do
  include GraphqlHelpers

  let_it_be(:member_role) { create(:member_role, :read_admin_users) }
  let_it_be_with_refind(:current_user) { create(:admin) }

  let(:input) { { id: member_role.to_global_id.to_s } }

  let(:fields) do
    <<~FIELDS
      errors
      memberRole {
        id
      }
    FIELDS
  end

  let(:mutation) { graphql_mutation(:member_role_admin_delete, input, fields) }

  subject(:delete_admin_member_role) { graphql_mutation_response(:member_role_admin_delete) }

  shared_examples 'a mutation that deletes a member role' do
    it 'returns success' do
      post_graphql_mutation(mutation, current_user: current_user)

      expect(delete_admin_member_role).to be_present
      expect(delete_admin_member_role['errors']).to be_empty
      expect(delete_admin_member_role['memberRole']['id']).to eq(member_role.to_global_id.to_s)
      expect(graphql_errors).to be_nil
    end

    it 'deletes the member role' do
      expect { post_graphql_mutation(mutation, current_user: current_user) }
        .to change { MemberRole.count }.by(-1)
    end
  end

  context 'without the custom roles feature' do
    before do
      stub_licensed_features(custom_roles: false)
    end

    it_behaves_like 'a mutation that returns a top-level access error'
  end

  context 'with the custom roles feature' do
    before do
      stub_licensed_features(custom_roles: true)
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL', :delete_admin_member_role do
      let(:user) { current_user }
      let(:boundary_object) { :instance }
      let(:mutation) { graphql_mutation(:member_role_admin_delete, input, 'errors') }
      let(:request) { post_graphql_mutation(mutation, token: { personal_access_token: pat }) }
    end

    context 'when on SaaS', :saas_gitlab_com_subscriptions do
      it_behaves_like 'a mutation that deletes a member role'
    end

    context 'when on self-managed' do
      it_behaves_like 'a mutation that deletes a member role'

      context 'with a granular personal access token' do
        let(:request) { post_graphql_mutation(mutation, token: { personal_access_token: pat }) }

        let(:pat) do
          create(:granular_pat, user: current_user, boundary: ::Authz::Boundary.for(:instance),
            permissions: permissions.map do |permission|
              ::Authz::PermissionGroups::Assignable.preferred_for_permission(permission).name
            end)
        end

        context 'when the token can also read admin roles and member roles' do
          let(:permissions) { %i[delete_admin_member_role read_admin_role read_member_role] }

          it 'returns the deleted admin role', :aggregate_failures do
            request

            expect(graphql_errors).to be_nil
            expect(delete_admin_member_role['memberRole']['id']).to eq(member_role.to_global_id.to_s)
          end
        end

        context 'when the token can read member roles but not admin roles' do
          let(:permissions) { %i[delete_admin_member_role read_member_role] }

          it 'deletes the admin role without returning it', :aggregate_failures do
            expect { request }.to change { MemberRole.count }.by(-1)

            expect(graphql_errors).to be_nil
            expect(delete_admin_member_role['errors']).to be_empty
            expect(delete_admin_member_role['memberRole']).to be_nil
          end
        end
      end

      context 'when current user is not an admin' do
        before do
          current_user.update!(admin: false)
        end

        it_behaves_like 'a mutation that returns a top-level access error'
      end

      context 'with invalid arguments' do
        let(:input) { { id: 'gid://gitlab/MemberRole/-1' } }

        it_behaves_like 'a mutation that returns a top-level access error'
      end

      context 'with missing arguments' do
        let(:input) { {} }

        it 'returns an error' do
          post_graphql_mutation(mutation, current_user: current_user)

          expect_graphql_errors_to_include(/was provided invalid value for id/)
        end
      end

      context 'when member role is not an admin role' do
        let(:member_role) { create(:member_role, :guest, :read_code, :instance) }

        it_behaves_like  'a mutation that returns top-level errors',
          errors: ['This mutation is restricted to deleting admin roles only']
      end

      context 'when member role is already assigned to a user' do
        let_it_be(:user_member_role) { create(:user_member_role, member_role: member_role) }

        it 'returns an error' do
          post_graphql_mutation(mutation, current_user: current_user)

          expect(delete_admin_member_role['errors']).to eq([
            'Admin role is assigned to one or more users. Remove role from all users, then delete role.'
          ])
        end
      end
    end
  end
end
