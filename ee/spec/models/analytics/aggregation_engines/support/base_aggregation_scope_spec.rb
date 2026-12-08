# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Analytics::AggregationEngines::Support::BaseAggregationScope, feature_category: :value_stream_management do
  using RSpec::Parameterized::TableSyntax

  # Every record the factories create belongs to this one organization.
  let_it_be(:organization) { create(:common_organization) }
  let_it_be(:group) { create(:group, organization: organization) }
  let_it_be(:project) { create(:project, group: group) }

  describe '.prepare_base_aggregation_scope' do
    subject(:sql) { engine.prepare_base_aggregation_scope(objects).to_sql }

    context 'when the path column has the organization prefix' do
      let(:engine) { Analytics::AggregationEngines::Contributions }

      context 'with a group and a project' do
        let(:objects) { [group, project] }

        it 'selects rows by the traversal paths of the namespaces', :aggregate_failures do
          expect(sql).to include(
            "startsWith(`contributions_new`.`path`, '#{group.traversal_path(with_organization: true)}')")
          expect(sql).to include("startsWith(`contributions_new`.`path`, " \
            "'#{project.project_namespace.traversal_path(with_organization: true)}')")
        end
      end

      context 'with the only organization of the instance' do
        let(:objects) { organization }

        it 'selects every row' do
          expect(sql).not_to include('WHERE')
        end
      end

      context 'with an organization when the instance has another organization' do
        let(:objects) { organization }

        before_all do
          create(:organization)
        end

        it 'selects rows by the organization prefix' do
          expect(sql).to include("startsWith(`contributions_new`.`path`, '#{organization.id}/')")
        end
      end
    end

    context 'with user ids' do
      subject(:sql) { engine.prepare_base_aggregation_scope(group, user_ids: user_ids).to_sql }

      let(:user_ids) { [11, 12] }

      where(:engine, :column) do
        Analytics::AggregationEngines::MergeRequests | 'author_id'
        Analytics::AggregationEngines::Contributions | 'author_id'
        Analytics::AggregationEngines::AiUsageEvents | 'user_id'
        Analytics::AggregationEngines::DuoWorkflows  | 'user_id'
        Analytics::AggregationEngines::DuoToolCalls  | 'user_id'
        Analytics::AggregationEngines::Pipelines | 'user_id'
        Analytics::AggregationEngines::Deployments | 'user_id'
        Analytics::AggregationEngines::CodeSuggestions | 'user_id'
        Analytics::AggregationEngines::AgentPlatformSessions | 'user_id'
      end

      with_them do
        it 'adds the user condition on top of the path condition', :aggregate_failures do
          expect(sql).to include('startsWith(')
          expect(sql).to include("`#{engine.table_name}`.`#{column}` IN (11, 12)")
        end
      end

      context 'with an engine that marks deleted rows' do
        let(:engine) { Analytics::AggregationEngines::MergeRequests }

        it 'lets delete rows through the user condition' do
          expect(sql).to include('`merge_requests`.`author_id` IN (11, 12) OR `merge_requests`.`_siphon_deleted` = 1')
        end
      end

      context 'with an engine without a deleted marker' do
        let(:engine) { Analytics::AggregationEngines::AiUsageEvents }

        it 'adds no delete condition' do
          expect(sql).not_to include('_siphon_deleted')
        end
      end

      context 'with the only organization of the instance' do
        subject(:sql) { engine.prepare_base_aggregation_scope(organization, user_ids: user_ids).to_sql }

        let(:engine) { Analytics::AggregationEngines::AiUsageEvents }

        it 'adds only the user condition' do
          expect(sql).to match(/WHERE `ai_usage_events`.`user_id` IN \(11, 12\)\z/)
        end
      end

      context 'with an empty list' do
        let(:engine) { Analytics::AggregationEngines::AiUsageEvents }
        let(:user_ids) { [] }

        it 'selects no rows' do
          expect(sql).to include('1=0')
        end
      end
    end

    context 'without scope objects' do
      let(:engine) { Analytics::AggregationEngines::Contributions }
      let(:objects) { [] }

      it 'raises an error' do
        expect { sql }.to raise_error(ArgumentError, /at least one scope object/)
      end
    end
  end
end
