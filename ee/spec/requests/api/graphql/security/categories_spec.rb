# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Group Security Categories', feature_category: :security_asset_inventories do
  include GraphqlHelpers

  let_it_be(:current_user) { create(:user) }
  let_it_be(:group) { create(:group) }
  let_it_be(:project) { create(:project, group: group) }

  before do
    stub_licensed_features(security_attributes: true)
  end

  describe 'Query security categories' do
    let(:query) do
      <<~QUERY
        query($fullPath: ID!) {
          group(fullPath: $fullPath) {
            id
            securityCategories {
              name
              description
              editableState
              id
              multipleSelection
              templateType
              securityAttributes {
                name
                color
                description
                editableState
                id
              }
            }
          }
        }
      QUERY
    end

    let(:variables) { { fullPath: group.full_path } }

    subject(:execute_query) do
      post_graphql(query, current_user: current_user, variables: variables)
    end

    context 'when user does not have permission' do
      it 'returns null security categories' do
        execute_query

        expect(graphql_data['group']).not_to be_nil
        expect(graphql_data['group']['securityCategories']).to be_nil
      end
    end

    context 'when user has permission' do
      before_all do
        group.add_owner(current_user)
      end

      context 'when no custom categories exist' do
        it 'returns default categories with namespace_id populated' do
          execute_query
          expect(graphql_errors).to be_nil

          categories = graphql_data_at(:group, :securityCategories)
          expect(categories).not_to be_empty

          expect(categories).to include(
            hash_including(
              'name' => be_present,
              'description' => be_present,
              'editableState' => be_present,
              'id' => be_present,
              'multipleSelection' => be_in([true, false]),
              'templateType' => be_present
            )
          )

          categories.each do |category|
            expect(category['securityAttributes']).to be_an(Array)
            next unless category['securityAttributes'].any?

            expect(category['securityAttributes'].first).to include(
              'name' => be_present,
              'color' => be_present,
              'description' => be_present,
              'editableState' => be_present,
              'id' => be_present
            )
          end
        end
      end

      context 'when custom categories exist' do
        let_it_be(:custom_category) do
          create(:security_category,
            namespace: group,
            name: 'Custom Security Category',
            description: 'A custom category for testing',
            multiple_selection: true)
        end

        let_it_be(:security_attribute) do
          create(:security_attribute,
            security_category: custom_category,
            namespace: group,
            name: 'Critical',
            color: '#FF0000',
            description: 'Critical security attribute')
        end

        it 'returns custom categories' do
          execute_query
          expect(graphql_errors).to be_nil

          categories = graphql_data_at(:group, :securityCategories)
          custom = categories.first
          expect(custom).to include(
            'name' => 'Custom Security Category',
            'description' => 'A custom category for testing',
            'multipleSelection' => true,
            'id' => custom_category.to_gid.to_s
          )

          expect(custom['securityAttributes']).to include(
            hash_including(
              'name' => 'Critical',
              'color' => '#FF0000',
              'description' => 'Critical security attribute',
              'id' => security_attribute.to_gid.to_s
            )
          )
        end
      end

      context 'when authenticated with a granular personal access token' do
        let(:user) { current_user }
        let(:boundary_object) { group }
        let(:request) { post_graphql(query, variables: variables, token: { personal_access_token: pat }) }

        it_behaves_like 'authorizing granular token permissions for GraphQL', %i[read_group read_security_attribute]

        context 'with read_group alone' do
          let(:pat) do
            create(:granular_pat, user: current_user, boundary: ::Authz::Boundary.for(group),
              permissions: [::Authz::PermissionGroups::Assignable.preferred_for_permission(:read_group).name])
          end

          it 'returns the group without its categories', :aggregate_failures do
            request

            expect(graphql_data['group']).to eq('id' => group.to_global_id.to_s, 'securityCategories' => nil)
            expect(graphql_errors.pluck('path')).to contain_exactly(['group', 'securityCategories', 0])
          end
        end

        context 'with read_group and read_security_attribute' do
          let(:pat) do
            create(:granular_pat, user: current_user, boundary: ::Authz::Boundary.for(group),
              permissions: %i[read_group read_security_attribute].map do |permission|
                ::Authz::PermissionGroups::Assignable.preferred_for_permission(permission).name
              end)
          end

          it 'returns the default categories and their attributes', :aggregate_failures do
            request

            expect_graphql_errors_to_be_empty
            expect(graphql_data_at(:group, :security_categories, :template_type)).to all(be_present)
            expect(graphql_data_at(:group, :security_categories, :security_attributes, :id)).to all(be_present)
          end

          context 'with a custom category' do
            let_it_be(:custom_category) { create(:security_category, namespace: group, name: 'Custom') }
            let_it_be(:security_attribute) do
              create(:security_attribute, security_category: custom_category, namespace: group, name: 'Critical')
            end

            it 'returns the category and its attributes', :aggregate_failures do
              request

              expect_graphql_errors_to_be_empty
              expect(graphql_data_at(:group, :security_categories, :id)).to contain_exactly(custom_category.to_gid.to_s)
              expect(graphql_data_at(:group, :security_categories, :security_attributes, :id))
                .to contain_exactly(security_attribute.to_gid.to_s)
            end

            it 'avoids N+1 queries' do
              control = ActiveRecord::QueryRecorder.new { request }

              other_category = create(:security_category, namespace: group, name: 'Other')
              create(:security_attribute, security_category: other_category, namespace: group, name: 'High')

              expect do
                post_graphql(query, variables: variables, token: { personal_access_token: pat })
              end.not_to exceed_query_limit(control)
            end
          end
        end
      end
    end
  end
end
