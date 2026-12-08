# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Query.ciCatalogResource.projectComponentUsages', feature_category: :pipeline_composition do
  include GraphqlHelpers

  let_it_be(:current_user, freeze: false) { create(:user) }
  let_it_be(:catalog_resource_project, freeze: false) { create(:project, :public) }
  let_it_be(:catalog_resource, freeze: false) do
    create(:ci_catalog_resource, :published, project: catalog_resource_project)
  end

  let_it_be(:version, freeze: false) { create(:ci_catalog_resource_version, catalog_resource: catalog_resource) }
  let_it_be(:component, freeze: false) do
    create(:ci_catalog_resource_component, catalog_resource: catalog_resource, version: version)
  end

  let_it_be(:using_project, freeze: false) { create(:project, :public) }

  let_it_be(:usage, freeze: false) do
    create(:catalog_resource_component_last_usage,
      component: component,
      catalog_resource: catalog_resource,
      used_by_project_id: using_project.id
    )
  end

  let(:query) do
    <<~GQL
      query {
        ciCatalogResource(fullPath: "#{catalog_resource_project.full_path}") {
          id
          projectComponentUsages {
            nodes {
              project {
                id
                fullPath
              }
              componentsUsed {
                component {
                  id
                  name
                }
                version {
                  id
                  name
                }
                lastUsedDate
                outdated
              }
            }
          }
        }
      }
    GQL
  end

  context 'when licensed' do
    before do
      stub_licensed_features(ci_component_usages_in_projects: true)
    end

    context 'when on SaaS' do
      before do
        stub_saas_features(ci_component_usages_in_projects: true)
      end

      context 'when user is a maintainer of the catalog resource project' do
        before_all do
          catalog_resource_project.add_maintainer(current_user)
        end

        it 'returns component usages grouped by project' do
          post_graphql(query, current_user: current_user)

          usages_data = graphql_data_at(:ci_catalog_resource, :project_component_usages, :nodes)

          expect(usages_data).to be_present
          expect(usages_data.size).to eq(1)

          project_usage = usages_data.first
          expect(project_usage['project']['fullPath']).to eq(using_project.full_path)

          components_used = project_usage['componentsUsed']
          expect(components_used.size).to eq(1)
          expect(components_used.first['component']['name']).to eq(component.name)
          expect(components_used.first['lastUsedDate']).to eq(usage.last_used_date.iso8601)
          expect(components_used.first['outdated']).to be(false)
        end

        context 'when a project uses an outdated component version' do
          let_it_be(:latest_version, freeze: false) do
            create(:ci_catalog_resource_version, semver: '2.0.0', catalog_resource: catalog_resource)
          end

          let_it_be(:old_component, freeze: false) do
            create(:ci_catalog_resource_component, catalog_resource: catalog_resource, version: version)
          end

          let_it_be(:outdated_project, freeze: false) { create(:project, :public) }
          let_it_be(:outdated_usage, freeze: false) do
            create(:catalog_resource_component_last_usage,
              component: old_component,
              catalog_resource: catalog_resource,
              used_by_project_id: outdated_project.id
            )
          end

          it 'returns outdated as true for the old version' do
            post_graphql(query, current_user: current_user)

            usages_data = graphql_data_at(:ci_catalog_resource, :project_component_usages, :nodes)
            outdated_project_usage = usages_data.find { |u| u['project']['fullPath'] == outdated_project.full_path }
            outdated_component = outdated_project_usage['componentsUsed'].find do |c|
              c['component']['id'] == old_component.to_global_id.to_s
            end

            expect(outdated_component['outdated']).to be(true)
          end
        end

        it 'does not produce N+1 queries' do
          control = ActiveRecord::QueryRecorder.new(skip_cached: true) do
            post_graphql(query, current_user: current_user)
          end

          using_project_2 = create(:project, :public)
          create(:catalog_resource_component_last_usage,
            component: component,
            catalog_resource: catalog_resource,
            used_by_project_id: using_project_2.id
          )

          # The added usage row costs one unbatched per-project query.
          # See https://gitlab.com/gitlab-org/gitlab/-/work_items/640423
          expect { post_graphql(query, current_user: current_user) }
            .not_to exceed_query_limit(control).with_threshold(1)
        end

        context 'with filtering' do
          let_it_be(:other_version, freeze: false) do
            create(:ci_catalog_resource_version, catalog_resource: catalog_resource)
          end

          let_it_be(:other_component, freeze: false) do
            create(:ci_catalog_resource_component,
              catalog_resource: catalog_resource, version: other_version, name: 'other-component')
          end

          let_it_be(:other_using_project, freeze: false) { create(:project, :public) }

          let_it_be(:other_usage, freeze: false) do
            create(:catalog_resource_component_last_usage,
              component: other_component,
              catalog_resource: catalog_resource,
              used_by_project_id: other_using_project.id)
          end

          def filtered_query(filters)
            args = filters.map { |k, v| "#{k}: #{v}" }.join(', ')

            <<~GQL
              query {
                ciCatalogResource(fullPath: "#{catalog_resource_project.full_path}") {
                  projectComponentUsages(#{args}) {
                    nodes {
                      project { fullPath }
                      componentsUsed {
                        component { name }
                        version { name }
                      }
                    }
                  }
                }
              }
            GQL
          end

          it 'filters by a single versionIds entry' do
            post_graphql(
              filtered_query(versionIds: %(["#{other_version.to_global_id}"])),
              current_user: current_user
            )

            usages_data = graphql_data_at(:ci_catalog_resource, :project_component_usages, :nodes)
            project_paths = usages_data.map { |u| u['project']['fullPath'] }
            expect(project_paths).to contain_exactly(other_using_project.full_path)
          end

          it 'filters by multiple versionIds entries' do
            post_graphql(
              filtered_query(versionIds: %(["#{version.to_global_id}", "#{other_version.to_global_id}"])),
              current_user: current_user
            )

            usages_data = graphql_data_at(:ci_catalog_resource, :project_component_usages, :nodes)
            project_paths = usages_data.map { |u| u['project']['fullPath'] }
            expect(project_paths).to contain_exactly(
              using_project.full_path,
              other_using_project.full_path
            )
          end

          it 'filters by componentName' do
            post_graphql(filtered_query(componentName: '"other-component"'), current_user: current_user)

            usages_data = graphql_data_at(:ci_catalog_resource, :project_component_usages, :nodes)
            project_paths = usages_data.map { |u| u['project']['fullPath'] }
            expect(project_paths).to contain_exactly(other_using_project.full_path)
          end

          it 'applies AND semantics when combining versionIds and componentName' do
            post_graphql(
              filtered_query(
                versionIds: %(["#{other_version.to_global_id}"]),
                componentName: '"other-component"'
              ),
              current_user: current_user
            )

            usages_data = graphql_data_at(:ci_catalog_resource, :project_component_usages, :nodes)
            project_paths = usages_data.map { |u| u['project']['fullPath'] }
            expect(project_paths).to contain_exactly(other_using_project.full_path)
          end

          it 'returns empty when filters do not intersect' do
            post_graphql(
              filtered_query(
                versionIds: %(["#{version.to_global_id}"]),
                componentName: '"other-component"'
              ),
              current_user: current_user
            )

            usages_data = graphql_data_at(:ci_catalog_resource, :project_component_usages, :nodes)
            expect(usages_data).to eq([])
          end

          it 'does not produce N+1 queries with filtering applied' do
            filtered = filtered_query(componentName: '"other-component"')

            control = ActiveRecord::QueryRecorder.new(skip_cached: true) do
              post_graphql(filtered, current_user: current_user)
            end

            another_using_project = create(:project, :public)
            create(:catalog_resource_component_last_usage,
              component: other_component,
              catalog_resource: catalog_resource,
              used_by_project_id: another_using_project.id
            )

            # The added usage row costs one unbatched per-project query.
            # See https://gitlab.com/gitlab-org/gitlab/-/work_items/640423
            expect { post_graphql(filtered, current_user: current_user) }
              .not_to exceed_query_limit(control).with_threshold(1)
          end
        end

        context 'with sorting' do
          # Three projects with distinct version + name profiles for deterministic ordering.
          let_it_be(:v_low, freeze: false) do
            create(:ci_catalog_resource_version, catalog_resource: catalog_resource, semver: '1.0.0')
          end

          let_it_be(:v_high, freeze: false) do
            create(:ci_catalog_resource_version, catalog_resource: catalog_resource, semver: '3.0.0')
          end

          let_it_be(:c_low, freeze: false) do
            create(:ci_catalog_resource_component,
              catalog_resource: catalog_resource, version: v_low, name: 'sortable')
          end

          let_it_be(:c_high, freeze: false) do
            create(:ci_catalog_resource_component,
              catalog_resource: catalog_resource, version: v_high, name: 'sortable')
          end

          let_it_be(:project_alpha, freeze: false) { create(:project, :public, name: 'alpha') }
          let_it_be(:project_zulu, freeze: false)  { create(:project, :public, name: 'zulu') }

          let_it_be(:alpha_usage, freeze: false) do
            create(:catalog_resource_component_last_usage,
              component: c_high, catalog_resource: catalog_resource,
              used_by_project_id: project_alpha.id)
          end

          let_it_be(:zulu_usage, freeze: false) do
            create(:catalog_resource_component_last_usage,
              component: c_low, catalog_resource: catalog_resource,
              used_by_project_id: project_zulu.id)
          end

          def sorted_query(sort_value)
            <<~GQL
              query {
                ciCatalogResource(fullPath: "#{catalog_resource_project.full_path}") {
                  projectComponentUsages(componentName: "sortable", sort: #{sort_value}) {
                    nodes { project { name } }
                  }
                }
              }
            GQL
          end

          def project_names_from_response
            graphql_data_at(:ci_catalog_resource, :project_component_usages, :nodes)
              .map { |u| u['project']['name'] }
          end

          it 'sorts by oldest version ascending by default' do
            query_no_sort = <<~GQL
              query {
                ciCatalogResource(fullPath: "#{catalog_resource_project.full_path}") {
                  projectComponentUsages(componentName: "sortable") {
                    nodes { project { name } }
                  }
                }
              }
            GQL

            post_graphql(query_no_sort, current_user: current_user)

            # zulu uses v1.0.0 (oldest), alpha uses v3.0.0
            expect(project_names_from_response).to eq(%w[zulu alpha])
          end

          it 'sorts by OLDEST_VERSION_DESC' do
            post_graphql(sorted_query('OLDEST_VERSION_DESC'), current_user: current_user)

            expect(project_names_from_response).to eq(%w[alpha zulu])
          end

          it 'sorts by PROJECT_NAME_ASC' do
            post_graphql(sorted_query('PROJECT_NAME_ASC'), current_user: current_user)

            expect(project_names_from_response).to eq(%w[alpha zulu])
          end

          it 'sorts by PROJECT_NAME_DESC' do
            post_graphql(sorted_query('PROJECT_NAME_DESC'), current_user: current_user)

            expect(project_names_from_response).to eq(%w[zulu alpha])
          end
        end
      end

      context 'when user is a developer of the catalog resource project' do
        before_all do
          catalog_resource_project.add_developer(current_user)
        end

        it 'returns null for projectComponentUsages' do
          post_graphql(query, current_user: current_user)

          expect(graphql_data_at(:ci_catalog_resource, :project_component_usages, :nodes)).to be_nil
        end
      end

      context 'when authenticated with a granular token' do
        let(:user) { current_user }
        let(:boundary_object) { catalog_resource_project }
        let(:request) { post_graphql(query, token: { personal_access_token: pat }) }
        let(:usage_path) { [:ciCatalogResource, :projectComponentUsages, :nodes, 0] }

        before_all do
          catalog_resource_project.add_maintainer(current_user)
        end

        it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
          [:read_catalog_resource, :read_project_component_usages] do
          let(:skipped_data_path) { [*usage_path, :componentsUsed, 0, :lastUsedDate] }
        end

        it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
          [:read_catalog_resource, :read_project_component_usages] do
          let(:skipped_data_path) { [*usage_path, :componentsUsed, 0, :component, :name] }
        end

        it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
          [:read_catalog_resource, :read_project_component_usages] do
          let(:skipped_data_path) { [*usage_path, :componentsUsed, 0, :version, :name] }
        end

        it_behaves_like 'denying a granular token that only authorizes the parent of a field',
          :read_catalog_resource do
          let(:parent_data_path) { [:ciCatalogResource, :id] }
          let(:field_data_path) { [:ciCatalogResource, :projectComponentUsages] }
        end

        context 'when a private project the user can read uses the component' do
          let_it_be(:private_project, freeze: false) do
            create(:project, :private, name: 'a-private-project', reporters: current_user)
          end

          let_it_be(:private_usage, freeze: false) do
            create(:catalog_resource_component_last_usage,
              component: component,
              catalog_resource: catalog_resource,
              used_by_project_id: private_project.id
            )
          end

          let(:usage_permissions) { [:read_catalog_resource, :read_project_component_usages] }
          let(:additional_scopes) { [] }
          let(:pat) do
            create(:granular_pat,
              user: current_user,
              boundary: ::Authz::Boundary.for(catalog_resource_project),
              permissions: usage_permissions.map { |permission| preferred_assignable(permission) },
              additional_scopes: additional_scopes
            )
          end

          let(:sorted_query) do
            <<~GQL
              query {
                ciCatalogResource(fullPath: "#{catalog_resource_project.full_path}") {
                  projectComponentUsages(sort: PROJECT_NAME_ASC) {
                    nodes { project { id } }
                  }
                }
              }
            GQL
          end

          def preferred_assignable(permission)
            ::Authz::PermissionGroups::Assignable.preferred_for_permission(permission).name
          end

          def consumer_project_ids
            graphql_data_at(:ci_catalog_resource, :project_component_usages, :nodes)
              .map { |node| node.dig('project', 'id') }
          end

          context 'when the project is outside the token boundary' do
            it 'leaves out the usage of the project', :aggregate_failures do
              request

              expect_graphql_errors_to_be_empty
              expect(consumer_project_ids).to contain_exactly(using_project.to_global_id.to_s)
            end

            it 'leaves the project out of the sort', :aggregate_failures do
              post_graphql(sorted_query, token: { personal_access_token: pat })

              expect_graphql_errors_to_be_empty
              expect(consumer_project_ids).to eq([using_project.to_global_id.to_s])
            end
          end

          context 'when the project is inside the token boundary' do
            let(:additional_scopes) do
              [{ boundary: ::Authz::Boundary.for(private_project), permissions: [preferred_assignable(:read_project)] }]
            end

            it 'returns the usage of the project', :aggregate_failures do
              request

              expect_graphql_errors_to_be_empty
              expect(consumer_project_ids).to contain_exactly(
                using_project.to_global_id.to_s,
                private_project.to_global_id.to_s
              )
            end
          end

          context 'with a legacy personal access token' do
            let(:pat) { create(:personal_access_token, user: current_user, scopes: %w[read_api]) }

            it 'returns the usage of the project', :aggregate_failures do
              request

              expect_graphql_errors_to_be_empty
              expect(consumer_project_ids).to contain_exactly(
                using_project.to_global_id.to_s,
                private_project.to_global_id.to_s
              )
            end

            context 'when the root namespace of another consumer project enforces fine-grained tokens' do
              let_it_be(:enforcing_group, freeze: false) { create(:group, :private, reporters: current_user) }
              let_it_be(:enforced_project, freeze: false) do
                create(:project, :private, group: enforcing_group, name: 'b-enforced-project')
              end

              let_it_be(:enforced_usage, freeze: false) do
                create(:catalog_resource_component_last_usage,
                  component: component,
                  catalog_resource: catalog_resource,
                  used_by_project_id: enforced_project.id
                )
              end

              before do
                ::NamespaceSetting.find_by!(namespace_id: enforcing_group.id).update!(
                  enforce_granular_tokens: true,
                  granular_tokens_enforced_after: Date.current
                )
              end

              it 'leaves out the usage of that project', :aggregate_failures do
                request

                expect_graphql_errors_to_be_empty
                expect(consumer_project_ids).to contain_exactly(
                  using_project.to_global_id.to_s,
                  private_project.to_global_id.to_s
                )
              end

              it 'leaves that project out of the sort', :aggregate_failures do
                post_graphql(sorted_query, token: { personal_access_token: pat })

                expect_graphql_errors_to_be_empty
                expect(consumer_project_ids).to eq(
                  [private_project, using_project].sort_by(&:name).map { |project| project.to_global_id.to_s }
                )
              end
            end
          end
        end

        context 'with many consumer projects' do
          shared_examples 'a token that does not produce N+1 queries' do
            it 'does not produce N+1 queries' do
              post_graphql(query, token: { personal_access_token: pat })

              control = ActiveRecord::QueryRecorder.new(skip_cached: true) do
                post_graphql(query, token: { personal_access_token: pat })
              end

              extra_project = create(:project, :public)
              create(:catalog_resource_component_last_usage,
                component: component,
                catalog_resource: catalog_resource,
                used_by_project_id: extra_project.id
              )

              expect { post_graphql(query, token: { personal_access_token: pat }) }
                .not_to exceed_query_limit(control).with_threshold(1)
            end
          end

          context 'with a granular token' do
            let(:pat) do
              create(:granular_pat,
                user: current_user,
                boundary: ::Authz::Boundary.for(catalog_resource_project),
                permissions: [:read_catalog_resource, :read_project_component_usages].map do |permission|
                  ::Authz::PermissionGroups::Assignable.preferred_for_permission(permission).name
                end
              )
            end

            it_behaves_like 'a token that does not produce N+1 queries'

            it 'does not produce N+1 queries for a private project outside the token boundary' do
              post_graphql(query, token: { personal_access_token: pat })

              control = ActiveRecord::QueryRecorder.new(skip_cached: true) do
                post_graphql(query, token: { personal_access_token: pat })
              end

              denied_project = create(:project, :private, reporters: current_user)
              create(:catalog_resource_component_last_usage,
                component: component,
                catalog_resource: catalog_resource,
                used_by_project_id: denied_project.id
              )

              expect { post_graphql(query, token: { personal_access_token: pat }) }
                .not_to exceed_query_limit(control)
            end
          end

          context 'with a legacy personal access token' do
            let(:pat) { create(:personal_access_token, user: current_user, scopes: %w[read_api]) }

            it_behaves_like 'a token that does not produce N+1 queries'

            it 'reads the enforcement setting of every root namespace in one query' do
              control = ActiveRecord::QueryRecorder.new(skip_cached: true) do
                post_graphql(query, token: { personal_access_token: pat })
              end

              create_list(:project, 2, :public).each do |extra_project|
                create(:catalog_resource_component_last_usage,
                  component: component,
                  catalog_resource: catalog_resource,
                  used_by_project_id: extra_project.id
                )
              end

              expect { post_graphql(query, token: { personal_access_token: pat }) }
                .not_to exceed_query_limit(control).for_query(/"namespace_settings"/)
            end
          end
        end
      end
    end
  end

  context 'when querying multiple catalog resources' do
    let_it_be(:second_project, freeze: false) { create(:project, :public) }
    let_it_be(:second_resource, freeze: false) { create(:ci_catalog_resource, :published, project: second_project) }
    let_it_be(:second_version, freeze: false) do
      create(:ci_catalog_resource_version, catalog_resource: second_resource)
    end

    let_it_be(:second_component, freeze: false) do
      create(:ci_catalog_resource_component, catalog_resource: second_resource, version: second_version)
    end

    let_it_be(:second_usage, freeze: false) do
      create(:catalog_resource_component_last_usage,
        component: second_component,
        catalog_resource: second_resource,
        used_by_project_id: create(:project, :public).id
      )
    end

    let(:multi_resource_query) do
      <<~GQL
        query {
          ciCatalogResources {
            nodes {
              projectComponentUsages {
                nodes {
                  project { id }
                }
              }
            }
          }
        }
      GQL
    end

    before do
      stub_licensed_features(ci_component_usages_in_projects: true)
      stub_saas_features(ci_component_usages_in_projects: true)
    end

    before_all do
      catalog_resource_project.add_maintainer(current_user)
      second_project.add_maintainer(current_user)
    end

    it 'returns an error when field call count limit is exceeded' do
      post_graphql(multi_resource_query, current_user: current_user)

      expect_graphql_errors_to_include(
        '"projectComponentUsages" field can be requested only for 1 CiCatalogResource(s) at a time.'
      )
    end
  end

  context 'when not licensed' do
    before do
      stub_licensed_features(ci_component_usages_in_projects: false)
      stub_saas_features(ci_component_usages_in_projects: false)
    end

    context 'when user is a maintainer' do
      before_all do
        catalog_resource_project.add_maintainer(current_user)
      end

      it 'returns null for componentUsages' do
        post_graphql(query, current_user: current_user)

        expect(graphql_data_at(:ci_catalog_resource, :project_component_usages)).to be_nil
      end
    end
  end
end
