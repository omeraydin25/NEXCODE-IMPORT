# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'getting group flow metrics', feature_category: :value_stream_management do
  include GraphqlHelpers

  let_it_be(:group) { create(:group) }
  let_it_be(:project1) { create(:project, :repository, namespace: group) }
  let_it_be(:project2) { create(:project, :repository, namespace: group) }
  let_it_be(:current_user) { create(:user, developer_of: group) }
  let_it_be(:production_environment1) { create(:environment, :production, project: project1) }
  let_it_be(:production_environment2) { create(:environment, :production, project: project2) }
  let_it_be(:other_group) { create(:group) }

  let(:full_path) { group.full_path }
  let(:context) { :group }

  before do
    stub_licensed_features(cycle_analytics_for_groups: true)
  end

  shared_examples 'unavailable when unlicensed' do
    context 'when cycle analytics is not licensed' do
      before do
        stub_licensed_features(cycle_analytics_for_groups: false)
      end

      it 'returns nil' do
        expect(result).to be_nil
      end
    end
  end

  it_behaves_like 'value stream analytics flow metrics issueCount examples' do
    context 'when filtering the project ids' do
      let(:query) do
        <<~QUERY
          query($path: ID!, $projectIds: [ID!], $from: Time!, $to: Time!) {
            group(fullPath: $path) {
              flowMetrics {
                issueCount(projectIds: $projectIds, from: $from, to: $to) {
                  value
                  unit
                  identifier
                  title
                }
              }
            }
          }
        QUERY
      end

      let(:variables) do
        {
          path: full_path,
          from: 20.days.ago.iso8601,
          to: 10.days.ago.iso8601,
          projectIds: [project1.id]
        }
      end

      it 'returns the correct count' do
        expect(result).to eq({
          'identifier' => 'issues',
          'unit' => nil,
          'value' => 2,
          'title' => n_('New issue', 'New issues', 2)
        })
      end
    end

    it_behaves_like 'unavailable when unlicensed'
  end

  it_behaves_like 'value stream analytics flow metrics deploymentCount examples' do
    let(:deployments) { [deployment1, deployment2, deployment3] }

    before do
      stub_licensed_features(cycle_analytics_for_groups: true)
      allow(::Gitlab::ClickHouse).to receive(:enabled_for_analytics?).and_return(false)

      deployments.each do |deployment|
        Dora::DailyMetrics.refresh!(deployment.environment, deployment.finished_at.to_date)
      end
    end

    context 'when ClickHouse is enabled' do
      before do
        allow(::Gitlab::ClickHouse).to receive(:enabled_for_analytics?).and_return(true)
        stub_feature_flags(dora_metrics_use_clickhouse: true)
      end

      it 'delegates to ClickhouseDeploymentCountService' do
        service = instance_double(::Analytics::CycleAnalytics::ClickHouse::DeploymentCountService, execute: 0)
        expect(::Analytics::CycleAnalytics::ClickHouse::DeploymentCountService).to receive(:new).and_return(service)

        result
      end

      context 'and dora_metrics_use_clickhouse feature flag is disabled' do
        before do
          stub_feature_flags(dora_metrics_use_clickhouse: false)
        end

        it 'uses DORA data' do
          expect(Dora::DailyMetrics).to receive(:for_environments).and_call_original

          result
        end
      end
    end

    context 'when filtering the project ids' do
      let(:query) do
        <<~QUERY
        query($path: ID!, $projectIds: [ID!], $from: Time!, $to: Time!) {
          group(fullPath: $path) {
            flowMetrics {
              deploymentCount(projectIds: $projectIds, from: $from, to: $to) {
                value
                unit
                identifier
                title
              }
            }
          }
        }
        QUERY
      end

      before do
        variables[:projectIds] = [project1.id]
      end

      it 'returns 1' do
        expect(result).to eq({
          'identifier' => 'deploys',
          'unit' => nil,
          'value' => 1,
          'title' => n_('Deploy', 'Deploys', 1)
        })
      end
    end

    context 'when counting deployments for a different group' do
      let(:full_path) { other_group.full_path }

      it 'returns 0 count' do
        other_group.add_developer(current_user)

        expect(result).to match(a_hash_including({ 'value' => 0 }))
      end
    end

    it_behaves_like 'unavailable when unlicensed'
  end

  it_behaves_like 'value stream analytics flow metrics leadTime examples' do
    context 'when filtering the project ids' do
      let(:query) do
        <<~QUERY
          query($path: ID!, $projectIds: [ID!], $from: Time!, $to: Time!) {
            group(fullPath: $path) {
              flowMetrics {
                leadTime(projectIds: $projectIds, from: $from, to: $to) {
                  value
                }
              }
            }
          }
        QUERY
      end

      let(:variables) do
        {
          path: full_path,
          from: 16.days.ago.iso8601,
          to: 10.days.ago.iso8601,
          projectIds: [project1.id]
        }
      end

      it 'returns the correct count' do
        expect(result).to eq({ 'value' => 4 })
      end
    end

    it_behaves_like 'unavailable when unlicensed'
  end

  it_behaves_like 'value stream analytics flow metrics cycleTime examples' do
    context 'when filtering the project ids' do
      let(:query) do
        <<~QUERY
          query($path: ID!, $projectIds: [ID!], $from: Time!, $to: Time!) {
            group(fullPath: $path) {
              flowMetrics {
                cycleTime(projectIds: $projectIds, from: $from, to: $to) {
                  value
                }
              }
            }
          }
        QUERY
      end

      let(:variables) do
        {
          path: full_path,
          from: 16.days.ago.iso8601,
          to: 10.days.ago.iso8601,
          projectIds: [project1.id]
        }
      end

      it 'returns the correct count' do
        expect(result).to eq({ 'value' => 4 })
      end
    end

    it_behaves_like 'unavailable when unlicensed'
  end

  it_behaves_like 'value stream analytics flow metrics issuesCompleted examples' do
    context 'when filtering the project ids' do
      let(:query) do
        <<~QUERY
          query($path: ID!, $projectIds: [ID!], $from: Time!, $to: Time!) {
            group(fullPath: $path) {
              flowMetrics {
                issuesCompletedCount(projectIds: $projectIds, from: $from, to: $to) {
                  value
                  unit
                  identifier
                  title
                }
              }
            }
          }
        QUERY
      end

      let(:variables) do
        {
          path: full_path,
          from: 20.days.ago.iso8601,
          to: 10.days.ago.iso8601,
          projectIds: [project1.id]
        }
      end

      it 'returns the correct count' do
        expect(result).to eq({
          'identifier' => 'issues_completed',
          'unit' => n_('issue', 'issues', 2),
          'value' => 2,
          'title' => "Issues Completed"
        })
      end
    end

    it_behaves_like 'unavailable when unlicensed'
  end

  it_behaves_like 'value stream analytics flow metrics timeToMerge examples' do
    it_behaves_like 'unavailable when unlicensed'
  end

  describe 'granular token authorization' do
    let(:user) { current_user }
    let(:boundary_object) { group }
    let(:request) { post_graphql(query, token: { personal_access_token: pat }) }
    let(:query) do
      <<~QUERY
        query {
          group(fullPath: "#{full_path}") {
            flowMetrics {
              issueCount(from: "#{20.days.ago.iso8601}", to: "#{10.days.ago.iso8601}") { value identifier }
              issuesCompletedCount(from: "#{20.days.ago.iso8601}", to: "#{10.days.ago.iso8601}") {
                value
                links { name url }
              }
            }
          }
        }
      QUERY
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL', [:read_cycle_analytics, :read_group]

    it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_group do
      let(:parent_data_path) { %i[group] }
      let(:field_data_path) { %i[group flow_metrics] }
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      [:read_cycle_analytics, :read_group] do
      let(:skipped_data_path) { %i[group flow_metrics issue_count identifier] }
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      [:read_cycle_analytics, :read_group] do
      let(:skipped_data_path) { %i[group flow_metrics issues_completed_count links name] }
    end
  end
end
