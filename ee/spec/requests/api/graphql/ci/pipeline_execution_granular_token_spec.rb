# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Reading pipeline execution data in EE with a fine-grained personal access token',
  feature_category: :continuous_integration do
  include GraphqlHelpers

  let_it_be(:project) do
    create(:project, :private, :repository, merge_pipelines_enabled: true, merge_trains_enabled: true)
  end

  let_it_be(:user) { create(:user, maintainer_of: project) }

  let(:boundary_object) { project }
  let(:request) { post_graphql(query, token: { personal_access_token: pat }) }

  def project_query(fields)
    graphql_query_for(:project, { full_path: project.full_path }, "id #{fields}")
  end

  describe 'code quality' do
    let_it_be(:pipeline) { create(:ci_pipeline, :success, :with_codequality_reports, project: project) }

    let(:query) do
      project_query(query_graphql_field(:pipeline, { iid: pipeline.iid.to_s },
        'codeQualityReportSummary { count } codeQualityReports { nodes { description } }'))
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      [:read_project, :read_pipeline] do
      let(:skipped_data_path) { %i[project pipeline code_quality_report_summary count] }
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      [:read_project, :read_pipeline] do
      let(:skipped_data_path) { %i[project pipeline code_quality_reports nodes] + [0, :description] }
    end
  end

  describe 'Project.codeCoverageSummary' do
    let(:query) { project_query('codeCoverageSummary { averageCoverage }') }

    before_all do
      create(:ci_daily_build_group_report_result, project: project)
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      [:read_project, :read_pipeline] do
      let(:skipped_data_path) { %i[project code_coverage_summary average_coverage] }
    end

    it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_project do
      let(:parent_data_path) { %i[project id] }
      let(:field_data_path) { %i[project code_coverage_summary] }
    end
  end

  describe 'Group.codeCoverageActivities' do
    let_it_be(:group) { create(:group, :private) }
    let_it_be(:group_project) { create(:project, group: group) }
    let_it_be(:group_user) { create(:user, maintainer_of: group) }

    let(:user) { group_user }
    let(:boundary_object) { group }
    let(:query) do
      graphql_query_for(:group, { full_path: group.full_path },
        query_graphql_field(:code_coverage_activities, { start_date: 1.week.ago.to_date.to_s },
          'nodes { averageCoverage }'))
    end

    before_all do
      create(:ci_daily_build_group_report_result, project: group_project, group: group)
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type', :read_group do
      let(:skipped_data_path) { %i[group code_coverage_activities nodes] + [0, :average_coverage] }
    end
  end

  describe 'merge trains' do
    let_it_be(:merge_request) do
      create(:merge_request, :on_train, source_project: project, target_project: project, author: user)
    end

    let(:query) do
      project_query(<<~FIELDS)
        mergeTrains {
          nodes {
            targetBranch
            cars { nodes { id userPermissions { deleteMergeTrainCar } } }
          }
        }
      FIELDS
    end

    before do
      stub_licensed_features(merge_pipelines: true, merge_trains: true)
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL', [:read_project, :read_merge_train]

    it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_project do
      let(:parent_data_path) { %i[project id] }
      let(:field_data_path) { %i[project merge_trains] }
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      [:read_project, :read_merge_train] do
      let(:skipped_data_path) do
        %i[project merge_trains nodes] + [0, :cars, :nodes, 0, :user_permissions, :delete_merge_train_car]
      end
    end

    context 'when read through the merge request' do
      let(:query) do
        project_query(query_graphql_field(:merge_request, { iid: merge_request.iid.to_s }, 'mergeTrainCar { id }'))
      end

      it_behaves_like 'denying a granular token that only authorizes the parent of a field',
        [:read_project, :read_merge_request] do
        let(:parent_data_path) { %i[project merge_request] }
        let(:field_data_path) { %i[project merge_request merge_train_car] }
      end

      it 'returns the car to a token that can read merge trains' do
        token = create(:granular_pat, user: user, boundary: ::Authz::Boundary.for(project),
          permissions: %w[read_project read_merge_request read_merge_train])

        post_graphql(query, token: { personal_access_token: token })

        expect(graphql_errors).to be_nil
        expect(graphql_data_at(:project, :merge_request, :merge_train_car, :id)).to be_present
      end
    end

    context 'when the project is public' do
      let_it_be(:public_project) do
        create(:project, :public, :repository, merge_pipelines_enabled: true, merge_trains_enabled: true)
      end

      let_it_be(:public_merge_request) do
        create(:merge_request, :on_train, source_project: public_project, target_project: public_project)
      end

      it 'returns the cars with their train to a token that holds no permission on the project' do
        query = graphql_query_for(:project, { full_path: public_project.full_path },
          'mergeTrains { nodes { cars { nodes { id } } } }')

        post_graphql(query, token: { personal_access_token: create(:granular_pat, user: create(:user)) })

        expect(graphql_errors).to be_nil
        expect(graphql_data_at(:project, :merge_trains, :nodes, 0, :cars, :nodes, 0, :id))
          .to eq(public_merge_request.merge_train_car.to_global_id.to_s)
      end
    end
  end

  describe 'pipeline subscriptions' do
    let_it_be(:upstream) { create(:project, :public) }
    let_it_be(:downstream) { create(:project, :private) }
    let_it_be(:subscription_user) { create(:user, maintainer_of: [upstream, downstream]) }

    let(:user) { subscription_user }

    before_all do
      create(:ci_subscriptions_project, upstream_project: upstream, downstream_project: downstream)
    end

    def subscriptions_query(requested_project, field)
      graphql_query_for(:project, { full_path: requested_project.full_path },
        "id #{field} { nodes { id upstreamProject { name namespace { name } } downstreamProject { name } } }")
    end

    context 'when the upstream project lists its downstream subscriptions' do
      let(:boundary_object) { upstream }
      let(:query) { subscriptions_query(upstream, 'ciDownstreamProjectSubscriptions') }

      it_behaves_like 'authorizing granular token permissions for GraphQL',
        [:read_project, :read_pipeline_subscription]

      it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_project do
        let(:parent_data_path) { %i[project id] }
        let(:field_data_path) { %i[project ci_downstream_project_subscriptions nodes] + [0] }
      end

      it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
        [:read_project, :read_pipeline_subscription] do
        let(:skipped_data_path) do
          %i[project ci_downstream_project_subscriptions nodes] + [0, :downstream_project, :name]
        end
      end

      it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
        [:read_project, :read_pipeline_subscription] do
        let(:skipped_data_path) do
          %i[project ci_downstream_project_subscriptions nodes] + [0, :upstream_project, :namespace, :name]
        end
      end
    end

    context 'when the downstream project lists its upstream subscriptions' do
      let(:boundary_object) { downstream }
      let(:query) { subscriptions_query(downstream, 'ciUpstreamProjectSubscriptions') }

      it_behaves_like 'authorizing granular token permissions for GraphQL',
        [:read_project, :read_pipeline_subscription]

      it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
        [:read_project, :read_pipeline_subscription] do
        let(:skipped_data_path) do
          %i[project ci_upstream_project_subscriptions nodes] + [0, :upstream_project, :name]
        end
      end
    end

    describe 'the deprecated ciSubscribedProjects field' do
      let(:boundary_object) { upstream }
      let(:query) do
        graphql_query_for(:project, { full_path: upstream.full_path },
          'id ciSubscribedProjects { nodes { id downstreamProject { name } } }')
      end

      it_behaves_like 'authorizing granular token permissions for GraphQL',
        [:read_project, :read_pipeline_subscription]

      it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_project do
        let(:parent_data_path) { %i[project id] }
        let(:field_data_path) { %i[project ci_subscribed_projects nodes] + [0] }
      end

      it 'returns the subscription to a token that can read pipeline subscriptions' do
        token = create(:granular_pat, user: user, boundary: ::Authz::Boundary.for(upstream),
          permissions: %w[read_project read_pipeline_subscription])

        post_graphql(query, token: { personal_access_token: token })

        expect(graphql_errors).to be_nil
        expect(graphql_data_at(:project, :ci_subscribed_projects, :nodes, 0, :id)).to be_present
      end
    end
  end
end
