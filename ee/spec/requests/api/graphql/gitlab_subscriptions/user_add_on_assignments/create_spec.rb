# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'UserAddOnAssignmentCreate', feature_category: :seat_cost_management do
  include GraphqlHelpers
  shared_examples 'empty response' do
    it 'returns nil' do
      post_graphql_mutation(mutation, current_user: current_user)

      expect(mutation_response).to be_nil
    end
  end

  shared_examples 'error response' do |error_message|
    it 'returns expected errors' do
      post_graphql_mutation(mutation, current_user: current_user)

      expect(mutation_response["errors"]).to include(error_message)
      expect(mutation_response["addOnPurchase"]).to be_nil
      expect(mutation_response["user"]).to be_nil
    end
  end

  shared_examples 'success response' do
    it 'returns expected response' do
      post_graphql_mutation(mutation, current_user: current_user)

      expect(mutation_response["errors"]).to eq([])
      expect(mutation_response["addOnPurchase"]).to eq(expected_response)
      expect(mutation_response["user"]).to include(
        'name' => assignee_user.name,
        'username' => assignee_user.username,
        'addOnAssignments' => { 'nodes' => [{ 'addOnPurchase' => expected_response }] }
      )
    end
  end

  shared_examples 'records the seat assignment author' do
    it 'records the signed-in user on the create version' do
      post_graphql_mutation(mutation, current_user: current_user)

      versions = GitlabSubscriptions::UserAddOnAssignmentVersion
        .where(purchase_id: add_on_purchase.id, user_id: assignee_user.id, event: 'create')
      expect(versions.pluck(:whodunnit)).to contain_exactly(current_user.id.to_s)
    end
  end

  shared_examples 'avoids N+1 database queries' do
    it 'issues same number of queries', :request_store do
      create(:gitlab_subscription_user_add_on_assignment, add_on_purchase: additional_purchase, user: assignee_user)

      post_graphql_mutation(mutation, current_user: current_user)
      expect(graphql_data_at(:user_add_on_assignment_create, :user, :add_on_assignments, :nodes).count).to eq 2

      control = ActiveRecord::QueryRecorder.new(skip_cached: false) do
        post_graphql_mutation(mutation, current_user: current_user)
      end

      create(:gitlab_subscription_user_add_on_assignment, add_on_purchase: another_purchase, user: assignee_user)

      expect do
        post_graphql_mutation(mutation, current_user: current_user)
      end.to issue_same_number_of_queries_as(control)
      expect(graphql_data_at(:user_add_on_assignment_create, :user, :add_on_assignments, :nodes).count).to eq 3
    end
  end

  shared_examples 'validates the query' do
    context 'when current_user is admin' do
      let(:current_user) { create(:admin) }

      it_behaves_like 'success response'
    end

    context 'when current_user is not owner or admin' do
      let_it_be(:namespace, freeze: false) { create(:group) }

      let(:current_user) { namespace.add_developer(create(:user)).user }

      it_behaves_like 'empty response'
    end

    context 'when the user is already assigned' do
      before do
        create(:gitlab_subscription_user_add_on_assignment, add_on_purchase: add_on_purchase, user: assignee_user)
      end

      it_behaves_like 'success response'
    end

    context 'when add_on_purchase_id does not exists' do
      let(:add_on_purchase_id) do
        global_id_of(id: non_existing_record_id, model_name: '::GitlabSubscriptions::AddOnPurchase')
      end

      it_behaves_like 'empty response'
    end

    context 'when ad_on_purchase has expired' do
      before do
        add_on_purchase.update!(expires_on: 1.day.ago)
      end

      it_behaves_like 'empty response'
    end

    context 'when user_id does not exists' do
      let(:user_id) { global_id_of(id: 666, model_name: '::User') }

      it_behaves_like 'empty response'
    end

    context 'when there are no free seats available' do
      before do
        add_on_purchase.assigned_users.create!(user: create(:user))
      end

      it_behaves_like 'error response', 'NO_SEATS_AVAILABLE'
    end

    context 'when user is guest' do
      let_it_be(:namespace, freeze: false) { create(:group) }

      let(:user_id) { global_id_of(namespace.add_guest(assignee_user).user) }

      it_behaves_like 'success response'
    end
  end

  let(:requested_fields) do
    <<-GQL
  errors
  addOnPurchase {
    id
    name
    purchasedQuantity
    assignedQuantity
  }
  user {
    name
    username

     addOnAssignments(addOnPurchaseIds: #{queried_purchase_ids}) {
      nodes {
        addOnPurchase {
          id
          name
          assignedQuantity
          purchasedQuantity
        }
      }
    }
  }
    GQL
  end

  let(:mutation) { graphql_mutation(:user_add_on_assignment_create, input, requested_fields) }
  let(:mutation_response) { graphql_mutation_response(:user_add_on_assignment_create) }
  let(:expected_response) do
    {
      "assignedQuantity" => 1,
      "id" => "gid://gitlab/GitlabSubscriptions::AddOnPurchase/#{add_on_purchase.id}",
      "purchasedQuantity" => 1,
      "name" => 'CODE_SUGGESTIONS'
    }
  end

  let_it_be(:add_on, freeze: false) { create(:gitlab_subscription_add_on) }
  let_it_be(:assignee_user, freeze: false) { create(:user) }
  let(:user_id) { global_id_of(assignee_user) }
  let(:add_on_purchase_id) { global_id_of(add_on_purchase) }
  let(:input) do
    {
      user_id: user_id,
      add_on_purchase_id: add_on_purchase_id
    }
  end

  let(:queried_purchase_ids) { prepare_variables([add_on_purchase_id]) }

  context 'on Gitlab.com/Saas', :saas_gitlab_com_subscriptions do
    let_it_be(:current_user, freeze: false) { create(:user) }
    let_it_be(:namespace, freeze: false) { create(:group) }
    let_it_be(:namespace_1, freeze: false) { create(:group) }
    let_it_be(:add_on_purchase, freeze: false) do
      create(:gitlab_subscription_add_on_purchase, namespace: namespace, add_on: add_on)
    end

    before_all do
      namespace.add_owner(current_user)
      namespace.add_developer(assignee_user)
    end

    it_behaves_like 'validates the query'

    it_behaves_like 'success response'

    it_behaves_like 'records the seat assignment author'

    it_behaves_like 'authorizing granular token permissions for GraphQL', :create_add_on_assignment do
      let(:user) { current_user }
      let(:boundary_object) { namespace }
      let(:mutation) { graphql_mutation(:user_add_on_assignment_create, input, 'errors') }
      let(:request) { post_graphql_mutation(mutation, token: { personal_access_token: pat }) }
    end

    context 'when a granular token reads the add-on purchase of the payload' do
      let(:user) { current_user }
      let(:boundary_object) { namespace }
      let(:mutation) { graphql_mutation(:user_add_on_assignment_create, input, 'errors addOnPurchase { id }') }
      let(:request) { post_graphql_mutation(mutation, token: { personal_access_token: pat }) }

      context 'when the token can assign seats and read add-on purchases' do
        let(:pat) do
          permissions = %i[create_add_on_assignment read_add_on_purchase].map do |permission|
            ::Authz::PermissionGroups::Assignable.preferred_for_permission(permission).name
          end

          create(:granular_pat, user: user, boundary: ::Authz::Boundary.for(boundary_object), permissions: permissions)
        end

        it 'returns the add-on purchase', :aggregate_failures do
          request

          expect_graphql_errors_to_be_empty
          expect(graphql_data_at(:user_add_on_assignment_create, :add_on_purchase, :id))
            .to eq(global_id_of(add_on_purchase).to_s)
        end
      end

      it_behaves_like 'denying a granular token that only authorizes the parent of a field',
        :create_add_on_assignment do
        let(:parent_data_path) { %i[user_add_on_assignment_create] }
        let(:field_data_path) { %i[user_add_on_assignment_create add_on_purchase] }
      end
    end

    context 'when user does not belong to namespace' do
      let(:user_id) { global_id_of(create(:user)) }

      it_behaves_like 'error response', 'INVALID_USER_MEMBERSHIP'
    end

    context 'when user belongs to subgroup' do
      let_it_be(:subgroup, freeze: false) { create(:group, parent: namespace) }

      before_all do
        subgroup.add_developer(create(:user))
      end

      it_behaves_like 'success response'
    end

    context 'when user belongs to project' do
      let_it_be(:project, freeze: false) { create(:project, namespace: namespace) }

      before_all do
        project.add_developer(assignee_user)
      end

      it_behaves_like 'success response'
    end

    context 'when user is member of shared group' do
      let_it_be(:invited_group, freeze: false) { create(:group) }

      before_all do
        invited_group.add_developer(assignee_user)

        create(:group_group_link, { shared_with_group: invited_group, shared_group: namespace })
      end

      it_behaves_like 'success response'
    end

    context 'when user is member of shared project' do
      let_it_be(:invited_group, freeze: false) { create(:group) }
      let_it_be(:project, freeze: false) { create(:project, namespace: namespace) }

      before_all do
        invited_group.add_developer(assignee_user)

        create(:project_group_link, project: project, group: invited_group)
      end

      it_behaves_like 'success response'
    end

    context 'when the query requests add on assignments that belong to a different namespace' do
      let_it_be(:additional_purchase, freeze: false) { create(:gitlab_subscription_add_on_purchase, add_on: add_on) }
      let(:queried_purchase_ids) { prepare_variables([add_on_purchase_id, global_id_of(additional_purchase)]) }

      before do
        create(:gitlab_subscription_user_add_on_assignment, add_on_purchase: additional_purchase, user: assignee_user)
      end

      it 'does not return the unauthorised assignments' do
        post_graphql_mutation(mutation, current_user: current_user)

        expect(graphql_data_at(:user_add_on_assignment_create, :user, :add_on_assignments, :nodes))
          .to match_array([{ 'addOnPurchase' => a_hash_including('id' => add_on_purchase_id.to_s) }])
      end

      it 'returns authorised assignments' do
        additional_purchase.namespace.add_owner(current_user)

        post_graphql_mutation(mutation, current_user: current_user)

        expect(graphql_data_at(:user_add_on_assignment_create, :user, :add_on_assignments, :nodes))
          .to match_array([
            { 'addOnPurchase' => a_hash_including('id' => add_on_purchase_id.to_s) },
            { 'addOnPurchase' => a_hash_including('id' => global_id_of(additional_purchase).to_s) }
          ])
      end
    end

    context 'when there are multiple add-on assignments for the user' do
      let_it_be(:additional_purchase, freeze: false) do
        create(:gitlab_subscription_add_on_purchase, add_on: add_on, namespace: namespace_1)
      end

      let(:another_purchase) { create(:gitlab_subscription_add_on_purchase, :duo_enterprise, namespace: namespace_1) }

      let(:queried_purchase_ids) do
        prepare_variables([add_on_purchase_id, global_id_of(additional_purchase), global_id_of(another_purchase)])
      end

      before_all do
        additional_purchase.namespace.add_owner(current_user)
        additional_purchase.namespace.update!(organization: add_on_purchase.namespace.organization)
      end

      it_behaves_like 'avoids N+1 database queries'
    end
  end

  context 'on self managed instances' do
    before do
      stub_saas_features(gitlab_com_subscriptions: false)
    end

    let(:current_user) { create(:admin) }
    let_it_be(:add_on_purchase, freeze: false) { create(:gitlab_subscription_add_on_purchase, add_on: add_on) }

    it_behaves_like 'validates the query'
    it_behaves_like 'success response'

    it_behaves_like 'records the seat assignment author' do
      let(:add_on_purchase) { create(:gitlab_subscription_add_on_purchase, :self_managed, add_on: add_on) }
    end

    context 'with a granular token on the instance boundary', :enable_admin_mode do
      let(:add_on_purchase) { create(:gitlab_subscription_add_on_purchase, :self_managed, add_on: add_on) }

      it_behaves_like 'authorizing granular token permissions for GraphQL', :create_add_on_assignment do
        let(:user) { current_user }
        let(:boundary_object) { :instance }
        let(:mutation) { graphql_mutation(:user_add_on_assignment_create, input, 'errors') }
        let(:request) { post_graphql_mutation(mutation, token: { personal_access_token: pat }) }
      end
    end

    context 'when current_user is not an admin' do
      let(:current_user) { create(:user) }

      it_behaves_like 'empty response'
    end

    context 'when user is not elgible for add-on' do
      let_it_be(:assignee_user, freeze: false) { create(:user, :ghost) }

      it_behaves_like 'error response', 'INVALID_USER_MEMBERSHIP'
    end

    context 'when there are multiple add-on assignments for the user' do
      let(:additional_purchase) { create(:gitlab_subscription_add_on_purchase, add_on: add_on) }
      let(:another_purchase) do
        create(:gitlab_subscription_add_on_purchase, :duo_enterprise, namespace: additional_purchase.namespace)
      end

      let(:queried_purchase_ids) do
        prepare_variables([add_on_purchase_id, global_id_of(additional_purchase), global_id_of(another_purchase)])
      end

      it_behaves_like 'avoids N+1 database queries'
    end
  end
end
