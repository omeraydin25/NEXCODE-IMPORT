# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Querying a maven virtual registry', feature_category: :virtual_registry do
  include GraphqlHelpers

  let_it_be(:current_user) { create(:user) }
  let_it_be(:group) { create(:group, :private) }
  let_it_be(:registry) { create(:virtual_registries_packages_maven_registry, :with_upstreams, group: group) }
  let_it_be(:upstream) { registry.upstreams.first }

  let(:global_id) { registry.to_gid }
  let(:query) do
    <<~GRAPHQL
      {
        virtualRegistriesPackagesMavenRegistry(id: "#{global_id}") {
          id
          name
          registryUpstreams {
            id
            position
            upstream {
              id
              name
              rulesCount
            }
          }
        }
      }
    GRAPHQL
  end

  let(:maven_registry_response) do
    post_graphql(query, current_user: current_user)
    graphql_data['virtualRegistriesPackagesMavenRegistry']
  end

  let(:virtual_registry_available) { false }

  let_it_be(:upstream_rule1) do
    create(:virtual_registries_packages_maven_upstream_rule, remote_upstream: upstream, rule_type: :allow)
  end

  let_it_be(:upstream_rule2) do
    create(:virtual_registries_packages_maven_upstream_rule, remote_upstream: upstream, rule_type: :deny)
  end

  shared_examples 'returns null for virtualRegistriesPackagesMavenRegistry' do
    it 'returns null for the virtualRegistriesPackagesMavenRegistry field' do
      expect(maven_registry_response).to be_nil
    end
  end

  before do
    allow(::VirtualRegistries::Packages::Maven).to receive(:virtual_registry_available?)
      .and_return(virtual_registry_available)
  end

  context 'when user does not have access' do
    it_behaves_like 'returns null for virtualRegistriesPackagesMavenRegistry'
  end

  context 'when user has access' do
    before_all do
      group.add_guest(current_user)
    end

    context 'when virtual registry is unavailable' do
      it_behaves_like 'returns null for virtualRegistriesPackagesMavenRegistry'
    end

    context 'when virtual registry is available' do
      let(:virtual_registry_available) { true }

      context 'when registry exists' do
        it 'returns registry for the mavenVirtualRegistry field' do
          expect(maven_registry_response['name']).to eq(registry.name)
        end

        it 'returns registry upstreams with upstream information' do
          registry_upstreams = maven_registry_response['registryUpstreams']
          upstream = registry_upstreams[0]['upstream']

          expect(registry_upstreams.length).to be 1
          expect(registry_upstreams[0]['position']).to be 1
          expect(upstream['name']).to eq('name')
          expect(upstream['rulesCount']).to eq(2)
        end

        context 'with a fine-grained personal access token' do
          let(:user) { current_user }
          let(:boundary_object) { group }
          let(:request) { post_graphql(query, token: { personal_access_token: pat }) }

          it_behaves_like 'authorizing granular token permissions for GraphQL', :read_maven_virtual_registry

          context 'when the token can read virtual registries' do
            let(:pat) do
              create(:granular_pat, user: user, boundary: ::Authz::Boundary.for(group),
                permissions: %w[read_virtual_registry])
            end

            it 'returns the registry with its upstreams', :aggregate_failures do
              request

              expect_graphql_errors_to_be_empty
              expect(graphql_data_at(:virtualRegistriesPackagesMavenRegistry, :registryUpstreams, :upstream, :name))
                .to contain_exactly('name')
            end
          end
        end
      end

      context 'when the registry has a local upstream alongside a remote one' do
        let_it_be(:local_group) { create(:group, :private, parent: group) }
        let_it_be(:local_upstream) do
          create(:virtual_registries_packages_maven_local_upstream, :local_group,
            group: group, local_group: local_group, name: 'in-house')
        end

        let_it_be(:local_registry_upstream) do
          create(:virtual_registries_packages_maven_registry_upstream, :with_local_upstream,
            registry: registry, local_upstream: local_upstream)
        end

        let(:query) do
          <<~GRAPHQL
            {
              virtualRegistriesPackagesMavenRegistry(id: "#{global_id}") {
                id
                name
                registryUpstreams {
                  id
                  position
                  targetUpstream {
                    __typename
                    ... on MavenUpstream { id name }
                    ... on MavenLocalUpstream {
                      id
                      name
                      localGroup { id fullPath }
                      localProject { id }
                    }
                  }
                }
              }
            }
          GRAPHQL
        end

        let(:rows) { maven_registry_response['registryUpstreams'] }
        let(:remote_row) { rows.find { |row| row.dig('targetUpstream', '__typename') == 'MavenUpstream' } }
        let(:local_row) { rows.find { |row| row.dig('targetUpstream', '__typename') == 'MavenLocalUpstream' } }

        it 'does not error, and does not null the registry' do
          expect(maven_registry_response).not_to be_nil
          expect(maven_registry_response['name']).to eq(registry.name)
          expect_graphql_errors_to_be_empty
        end

        it 'returns both kinds, in position order' do
          expect(rows.length).to eq(2)
          expect(rows.map { |row| row['position'] }).to eq([1, 2])
          expect(rows.map { |row| row.dig('targetUpstream', '__typename') }).to eq(%w[MavenUpstream MavenLocalUpstream])
        end

        it 'resolves the remote upstream as the target of the remote row' do
          expect(remote_row['targetUpstream']).to include('name' => 'name')
        end

        it 'resolves the local upstream and the group it serves packages from as the target of the local row' do
          expect(local_row['targetUpstream']).to include('name' => 'in-house')
          expect(local_row['targetUpstream']['localGroup']).to include('fullPath' => local_group.full_path)
          expect(local_row['targetUpstream']['localProject']).to be_nil
        end

        context 'when the viewer cannot read the local target' do
          let_it_be(:unrelated_group) { create(:group, :private) }
          let_it_be(:unrelated_local_upstream) do
            create(:virtual_registries_packages_maven_local_upstream, :local_group,
              group: group, local_group: unrelated_group, name: 'off-limits')
          end

          let_it_be(:unrelated_registry_upstream) do
            create(:virtual_registries_packages_maven_registry_upstream, :with_local_upstream,
              registry: registry, local_upstream: unrelated_local_upstream)
          end

          it 'still returns the row, with the target nulled' do
            row = rows.find { |r| r.dig('targetUpstream', 'name') == 'off-limits' }

            expect(row['targetUpstream']['localGroup']).to be_nil
            expect(row['targetUpstream']['localProject']).to be_nil
            expect_graphql_errors_to_be_empty
          end
        end

        context 'with a fine-grained personal access token' do
          let_it_be(:other_group) { create(:group, :private, guests: current_user) }
          let_it_be(:other_local_upstream) do
            create(:virtual_registries_packages_maven_local_upstream, :local_group,
              group: group, local_group: other_group, name: 'other-group')
          end

          let_it_be(:other_registry_upstream) do
            create(:virtual_registries_packages_maven_registry_upstream, :with_local_upstream,
              registry: registry, local_upstream: other_local_upstream)
          end

          let(:additional_scopes) { [] }
          let(:pat) do
            create(:granular_pat, user: current_user, boundary: ::Authz::Boundary.for(group),
              permissions: %w[read_group read_virtual_registry], additional_scopes: additional_scopes)
          end

          let(:token_rows) do
            post_graphql(query, token: { personal_access_token: pat })
            graphql_data_at(:virtualRegistriesPackagesMavenRegistry, :registryUpstreams)
          end

          let_it_be(:other_project) { create(:project, :private, group: other_group) }

          let(:other_group_row) { token_rows.find { |row| row.dig('targetUpstream', 'name') == 'other-group' } }
          let(:other_project_row) { token_rows.find { |row| row.dig('targetUpstream', 'name') == 'other-project' } }

          before_all do
            create(:virtual_registries_packages_maven_registry_upstream, :with_local_upstream,
              registry: registry,
              local_upstream: create(:virtual_registries_packages_maven_local_upstream,
                group: group, local_project: other_project, name: 'other-project'))
          end

          it 'returns the local upstreams and the target group inside the token boundary', :aggregate_failures do
            local = token_rows.find { |row| row.dig('targetUpstream', 'name') == 'in-house' }

            expect_graphql_errors_to_be_empty
            expect(local['targetUpstream']['localGroup']).to include('fullPath' => local_group.full_path)
            expect(other_group_row['targetUpstream']['localGroup']).to be_nil
          end

          context 'when the token also covers the other group' do
            let(:additional_scopes) { [{ boundary: ::Authz::Boundary.for(other_group), permissions: %w[read_group] }] }

            it 'returns the target group' do
              expect(other_group_row['targetUpstream']['localGroup']).to include('fullPath' => other_group.full_path)
            end
          end

          it 'returns the local upstream without the target project the token cannot read', :aggregate_failures do
            expect(other_project_row['targetUpstream']).to include('name' => 'other-project')
            expect(other_project_row['targetUpstream']['localProject']).to be_nil
            expect_graphql_errors_to_be_empty
          end

          context 'when the token also covers the target project' do
            let(:additional_scopes) do
              [{ boundary: ::Authz::Boundary.for(other_project), permissions: %w[read_project] }]
            end

            it 'returns the target project' do
              expect(other_project_row['targetUpstream']['localProject'])
                .to include('id' => other_project.to_global_id.to_s)
            end
          end
        end

        context 'when more upstreams are added' do
          let_it_be(:first_user) { create(:user) }
          let_it_be(:second_user) { create(:user) }

          let_it_be(:project_local_upstream) do
            create(:virtual_registries_packages_maven_local_upstream, group: group,
              local_project: create(:project, group: group), name: 'in-house-project')
          end

          let_it_be(:project_registry_upstream) do
            create(:virtual_registries_packages_maven_registry_upstream, :with_local_upstream,
              registry: registry, local_upstream: project_local_upstream)
          end

          # The project upstream costs an extra `project_group_links` lookup on top of
          # the one query the group upstream costs.
          # See https://gitlab.com/gitlab-org/gitlab/-/work_items/640423
          let(:added_local_rows) { 3 }

          before_all do
            group.add_guest(first_user)
            group.add_guest(second_user)
          end

          it 'avoids N+1 queries across the target upstream subtree' do
            control_count = ActiveRecord::QueryRecorder.new do
              post_graphql(query, current_user: first_user)
            end

            create(:virtual_registries_packages_maven_upstream, registries: [registry], name: 'extra-remote')
            add_local_upstream(:local_group, name: 'extra-group',
              local_group: create(:group, :private, parent: group))
            add_local_upstream(name: 'extra-project', local_project: create(:project, group: group))

            expect do
              post_graphql(query, current_user: second_user)
            end.not_to exceed_query_limit(control_count).with_threshold(added_local_rows)
            expect_graphql_errors_to_be_empty
          end

          it 'avoids N+1 queries across the target upstream subtree with a fine-grained token', :aggregate_failures do
            first_pat = granular_pat(first_user)
            control_count = ActiveRecord::QueryRecorder.new do
              post_graphql(query, token: { personal_access_token: first_pat })
            end

            create(:virtual_registries_packages_maven_upstream, registries: [registry], name: 'extra-remote')
            add_local_upstream(:local_group, name: 'extra-group',
              local_group: create(:group, :private, parent: group))
            add_local_upstream(name: 'extra-project', local_project: create(:project, group: group))
            second_pat = granular_pat(second_user)

            expect do
              post_graphql(query, token: { personal_access_token: second_pat })
            end.not_to exceed_query_limit(control_count).with_threshold(added_local_rows)
            expect_graphql_errors_to_be_empty
            expect(graphql_data_at(:virtualRegistriesPackagesMavenRegistry, :registryUpstreams, :targetUpstream))
              .to include(a_hash_including('name' => 'extra-project', 'localProject' => be_present))
          end

          def granular_pat(user)
            create(:granular_pat, user: user, boundary: ::Authz::Boundary.for(group),
              permissions: %w[read_group read_project read_virtual_registry])
          end

          def add_local_upstream(*traits, **attributes)
            create(:virtual_registries_packages_maven_registry_upstream, :with_local_upstream,
              registry: registry,
              local_upstream: create(:virtual_registries_packages_maven_local_upstream, *traits,
                group: group, **attributes))
          end
        end
      end

      context 'when multiple upstreams exist' do
        let_it_be(:first_user) { create(:user) }
        let_it_be(:second_user) { create(:user) }

        before_all do
          group.add_guest(first_user)
          group.add_guest(second_user)
        end

        it 'avoids N+1 queries with multiple upstreams and rules' do
          control_count = ActiveRecord::QueryRecorder.new do
            post_graphql(query, current_user: first_user)
          end

          registry1 = create(:virtual_registries_packages_maven_registry, group: group, name: 'test registry1')
          upstream1 = create(:virtual_registries_packages_maven_upstream, registries: [registry, registry1],
            name: 'test upstream1')
          create(:virtual_registries_packages_maven_upstream_rule, remote_upstream: upstream1, rule_type: :allow)
          create(:virtual_registries_packages_maven_upstream_rule, remote_upstream: upstream1, rule_type: :deny)

          expect do
            post_graphql(query, current_user: second_user)
          end.not_to exceed_query_limit(control_count)
          expect_graphql_errors_to_be_empty
        end
      end

      context 'when registry does not exist' do
        let(:global_id) { "gid://gitlab/VirtualRegistries::Packages::Maven::Registry/#{non_existing_record_id}" }

        it_behaves_like 'returns null for virtualRegistriesPackagesMavenRegistry'
      end
    end
  end
end
