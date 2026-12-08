# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'OrbitUpdate mutation', :saas_gitlab_com_subscriptions, feature_category: :knowledge_graph do
  include GraphqlHelpers

  let_it_be(:owner) { create(:user) }
  let_it_be(:developer) { create(:user) }
  let_it_be(:group) { create(:group) }

  let(:current_user) { owner }

  let(:mutation) do
    graphql_mutation(:orbit_update, input, 'group { id orbit { enabled } } errors')
  end

  let!(:orbit_promo_add_on) { create(:gitlab_subscription_add_on_purchase, :orbit_promo, namespace: group) }

  def mutation_response
    graphql_mutation_response(:orbit_update)
  end

  before_all do
    group.add_owner(owner)
    group.add_developer(developer)
  end

  before do
    stub_licensed_features(orbit: true)
    stub_config(knowledge_graph: { 'enabled' => true })
  end

  it_behaves_like 'authorizing granular token permissions for GraphQL', :update_knowledge_graph_setting do
    let(:user) { owner }
    let(:boundary_object) { group }
    let(:input) { { group_path: group.full_path, enabled: true } }
    let(:mutation) { graphql_mutation(:orbit_update, input, 'errors') }
    let(:request) { post_graphql_mutation(mutation, token: { personal_access_token: pat }) }
  end

  context 'with a granular token that can update the setting and read the group' do
    let(:input) { { group_path: group.full_path, enabled: true } }

    def assignable_names(*permissions)
      permissions.map { |permission| ::Authz::PermissionGroups::Assignable.preferred_for_permission(permission).name }
    end

    def granular_token(additional_scopes: [])
      create(:granular_pat, user: owner, boundary: ::Authz::Boundary.for(group),
        permissions: assignable_names(:update_knowledge_graph_setting, :read_group),
        additional_scopes: additional_scopes)
    end

    it 'returns the Orbit state of the group when the token can read Orbit data', :aggregate_failures do
      orbit_scope = { boundary: ::Authz::Boundary.for(:user), permissions: assignable_names(:read_orbit) }

      post_graphql_mutation(mutation,
        token: { personal_access_token: granular_token(additional_scopes: [orbit_scope]) })

      expect_graphql_errors_to_be_empty
      expect(graphql_data_at(:orbit_update, :group, :id)).to eq(group.to_global_id.to_s)
      expect(graphql_data_at(:orbit_update, :group, :orbit, :enabled)).to be(true)
    end

    it 'returns the group without the Orbit state when the token cannot read Orbit data', :aggregate_failures do
      post_graphql_mutation(mutation, token: { personal_access_token: granular_token })

      expect_graphql_errors_to_be_empty
      expect(graphql_data_at(:orbit_update, :group, :id)).to eq(group.to_global_id.to_s)
      expect(graphql_data_at(:orbit_update, :group, :orbit)).to be_nil
    end
  end

  context 'when enabling' do
    let(:input) { { group_path: group.full_path, enabled: true } }

    context 'as an owner' do
      it 'enables the knowledge graph for the group' do
        expect do
          post_graphql_mutation(mutation, current_user: current_user)
        end.to change { Analytics::KnowledgeGraph::EnabledNamespace.count }.by(1)

        expect(mutation_response).to include(
          'group' => hash_including('id' => group.to_global_id.to_s, 'orbit' => { 'enabled' => true }),
          'errors' => be_empty
        )
      end
    end

    context 'as a non-owner' do
      let(:current_user) { developer }

      it_behaves_like 'a mutation that returns a top-level access error'
    end

    context 'when already enabled' do
      before do
        create(:knowledge_graph_enabled_namespace, namespace: group)
      end

      it 'is idempotent' do
        expect do
          post_graphql_mutation(mutation, current_user: current_user)
        end.not_to change { Analytics::KnowledgeGraph::EnabledNamespace.count }

        expect(mutation_response).to include('errors' => be_empty)
      end
    end
  end

  context 'when disabling' do
    let(:input) { { group_path: group.full_path, enabled: false } }

    before do
      create(:knowledge_graph_enabled_namespace, namespace: group)
    end

    it 'disables the knowledge graph for the group' do
      expect do
        post_graphql_mutation(mutation, current_user: current_user)
      end.to change { Analytics::KnowledgeGraph::EnabledNamespace.count }.by(-1)

      expect(mutation_response).to include(
        'group' => hash_including('id' => group.to_global_id.to_s),
        'errors' => be_empty
      )
    end
  end

  context 'when group does not exist' do
    let(:input) { { group_path: 'nonexistent/path', enabled: true } }

    it_behaves_like 'a mutation that returns a top-level access error'
  end

  context 'when :orbit licensed feature is not available' do
    let!(:orbit_promo_add_on) { nil }

    let(:input) { { group_path: group.full_path, enabled: true } }

    before do
      stub_licensed_features(orbit: false)
    end

    it_behaves_like 'a mutation that returns a top-level access error'
  end

  context 'with the Orbit promo access gate' do
    let!(:orbit_promo_add_on) { nil }

    context 'when enabling' do
      let(:input) { { group_path: group.full_path, enabled: true } }

      context 'when the trial of the group has ended' do
        before do
          allow(::Analytics::Orbit::Trial).to receive(:status_for).with(group).and_return(
            instance_double(
              ::Gitlab::SubscriptionPortal::ProductTrialResponse, trial_active?: false, trial_ended?: true
            )
          )
        end

        it 'returns the trial reason' do
          post_graphql_mutation(mutation, current_user: current_user)

          expect(mutation_response['errors']).to eq(
            ['The GitLab Orbit trial for this group has ended. Add GitLab Credits to turn it on again.']
          )
        end
      end

      context 'when the group has an active orbit_promo add-on' do
        before do
          create(:gitlab_subscription_add_on_purchase, :orbit_promo, namespace: group)
        end

        it 'enables the knowledge graph for the group' do
          expect do
            post_graphql_mutation(mutation, current_user: current_user)
          end.to change { Analytics::KnowledgeGraph::EnabledNamespace.count }.by(1)
        end
      end
    end

    context 'when disabling a group without the add-on or a trial' do
      let(:input) { { group_path: group.full_path, enabled: false } }

      before do
        create(:knowledge_graph_enabled_namespace, namespace: group)
      end

      it 'disables the knowledge graph for the group' do
        expect do
          post_graphql_mutation(mutation, current_user: current_user)
        end.to change { Analytics::KnowledgeGraph::EnabledNamespace.count }.by(-1)
      end
    end
  end
end
