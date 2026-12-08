# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Mutations::Integrations::Exclusions::Create, feature_category: :integrations do
  include GraphqlHelpers

  let_it_be(:project) { create(:project) }
  let_it_be(:project2) { create(:project, :in_subgroup) }
  let_it_be(:admin_user) { create(:admin) }
  let_it_be(:user) { create(:user) }
  let(:current_user) { admin_user }
  let(:mutation) { graphql_mutation(:integration_exclusion_create, args, fields) }
  let(:args) do
    {
      'integrationName' => 'BEYOND_IDENTITY',
      'projectIds' => project_ids,
      'groupIds' => group_ids
    }
  end

  let(:fields) do
    <<~FIELDS
    exclusions{
      project{
        id
        name
        avatarUrl
      }
      group{
        id
        name
        avatarUrl
      }
    }
    FIELDS
  end

  let(:project_ids) { [project.to_global_id.to_s] }
  let(:group_ids) { [] }

  subject(:resolve_mutation) { post_graphql_mutation(mutation, current_user: current_user) }

  context 'when the user is not authorized' do
    let(:current_user) { user }

    it 'responds with an error' do
      resolve_mutation
      expect(graphql_errors.first['message']).to eq(
        Gitlab::Graphql::Authorize::AuthorizeResource::RESOURCE_ACCESS_ERROR
      )
    end
  end

  context 'when the user is authorized' do
    let(:current_user) { admin_user }

    it_behaves_like 'authorizing granular token permissions for GraphQL', :create_integration_exclusion do
      let(:user) { admin_user }
      let(:boundary_object) { :instance }
      let(:mutation) { graphql_mutation(:integration_exclusion_create, args, 'errors') }
      let(:request) { post_graphql_mutation(mutation, token: { personal_access_token: pat }) }
    end

    describe 'reading the created exclusions with a granular token' do
      let(:token_mutation) do
        graphql_mutation(:integration_exclusion_create, args, 'exclusions { project { id } } errors')
      end

      def create_exclusions_with(instance_permissions)
        pat = create(:granular_pat, user: admin_user, boundary: ::Authz::Boundary.for(:instance),
          permissions: instance_permissions,
          additional_scopes: [{ boundary: ::Authz::Boundary.for(project), permissions: [:read_project] }])

        post_graphql_mutation(token_mutation, token: { personal_access_token: pat })
      end

      it 'returns the exclusions to a token that also holds read_integration_exclusion', :aggregate_failures do
        create_exclusions_with(%i[create_integration_exclusion read_integration_exclusion])

        expect_graphql_errors_to_be_empty
        expect(graphql_data_at(:integration_exclusion_create, :exclusions, :project, :id))
          .to eq([project.to_global_id.to_s])
      end

      it 'returns no exclusion to a token that only holds create_integration_exclusion', :aggregate_failures do
        expect { create_exclusions_with([:create_integration_exclusion]) }.to change { Integration.count }.by(1)

        expect_graphql_errors_to_be_empty
        expect(graphql_data_at(:integration_exclusion_create, :errors)).to be_empty
        expect(graphql_data_at(:integration_exclusion_create, :exclusions)).to be_empty
      end
    end

    it 'creates inactive integrations for the projects' do
      expect { resolve_mutation }.to change { Integration.count }.from(0).to(1)
    end

    context 'when integrations exist for the projects' do
      let!(:instance_exclusion) { create(:beyond_identity_integration, :instance) }
      let!(:existing_exclusion) do
        create(:beyond_identity_integration, project: project2, active: false, inherit_from_id: instance_exclusion.id)
      end

      let(:project_ids) { [project, project2].map { |p| p.to_global_id.to_s } }

      it 'updates existing integrations and creates integrations for projects' do
        expect { resolve_mutation }.to change { Integration.count }.from(2).to(3)
        existing_exclusion.reload
        expect(existing_exclusion).not_to be_active
        expect(existing_exclusion.inherit_from_id).to be_nil
      end

      context 'when creating exclusions for groups' do
        let(:args) do
          {
            'integrationName' => 'BEYOND_IDENTITY',
            'projectIds' => project_ids,
            'groupIds' => [project2.group.to_global_id.to_s]
          }
        end

        it 'updates existing integrations and creates integrations for projects', :sidekiq_inline do
          expect { resolve_mutation }.to change { Integration.count }.from(2).to(4)
          expect(graphql_data['integrationExclusionCreate']['exclusions'].length).to eq(2)
          expect(graphql_data['integrationExclusionCreate']['exclusions']).to include(a_hash_including({
            'project' => nil, 'group' => a_hash_including({ 'id' => project2.group.to_global_id.to_s })
          }))
          expect(graphql_data['integrationExclusionCreate']['exclusions']).to include(a_hash_including({
            'project' => a_hash_including({ 'id' => project.to_global_id.to_s }), 'group' => nil
          }))
          expect(existing_exclusion).not_to be_active
          expect(existing_exclusion.inherit_from_id).to be_present
        end
      end
    end

    describe 'validations' do
      context 'when there are too many project ids in the request' do
        let(:project_ids) { (1..101).map { |id| "gid://gitlab/Project/#{id}" } }

        it 'responds with an error without changing exclusions' do
          expect(Integrations::Exclusions::CreateService).not_to receive(:new)
          resolve_mutation
          expect(graphql_errors).to include(a_hash_including('message' => "projectIds is too long (maximum is 100)"))
        end
      end

      context 'when project ids can be deduplicated' do
        let(:project_ids) { [project.to_global_id.to_s] * 2 }

        it 'deduplicates projects and creates an inactive integrations for the projects' do
          expect(Integrations::Exclusions::CreateService).to receive(:new)
            .with(a_hash_including(projects: [project])).and_call_original
          expect { resolve_mutation }.to change { Integration.count }.from(0).to(1)
          resolve_mutation
        end
      end

      context 'when there are too many group ids in the request' do
        let(:group_ids) { (1..101).map { |id| "gid://gitlab/Group/#{id}" } }

        it 'responds with an error without changing exclusions' do
          expect(Integrations::Exclusions::CreateService).not_to receive(:new)
          resolve_mutation
          expect(graphql_errors).to include(a_hash_including('message' => "groupIds is too long (maximum is 100)"))
        end
      end

      context 'when group ids can be deduplicated' do
        let(:project_ids) { [] }
        let(:group_ids) { [project2.group.to_global_id.to_s] * 2 }

        it 'deduplicates groups and creates inactive integrations for the groups' do
          expect(Integrations::Exclusions::CreateService).to receive(:new)
            .with(a_hash_including(groups: [project2.group])).and_call_original
          expect { resolve_mutation }.to change { Integration.count }.from(0).to(1)
          resolve_mutation
        end
      end
    end
  end
end
