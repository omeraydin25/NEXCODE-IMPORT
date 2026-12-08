# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Analytics::AiAnalytics::AgentPlatform::UserFlowCountService, feature_category: :value_stream_management do
  subject(:service_response) do
    described_class.new(
      current_user,
      namespace: container,
      from: from,
      to: to,
      fields: fields
    ).execute
  end

  let_it_be(:group) { create(:group) }
  let_it_be(:subgroup) { create(:group, parent: group) }
  let_it_be(:project) { create(:project, group: subgroup) }
  let_it_be(:project_namespace) { project.reload.project_namespace }
  let_it_be(:user1) { create(:user, developer_of: group) }
  let_it_be(:user2) { create(:user, developer_of: group) }

  let(:current_user) { user1 }
  let(:from) { Time.current }
  let(:to) { Time.current }
  let(:fields) { [] }

  before do
    allow(Gitlab::ClickHouse).to receive(:enabled_for_analytics?).and_return(true)
  end

  shared_examples 'common ai usage rate service' do
    # This shared examples requires the following variables
    # :expected_results

    context 'when the clickhouse is not available for analytics' do
      before do
        allow(Gitlab::ClickHouse).to receive(:enabled_for_analytics?).with(container).and_return(false)
      end

      it 'returns service error' do
        expect(service_response).to be_error

        message = s_('AiAnalytics|the ClickHouse data store is not available')
        expect(service_response.message).to eq(message)
      end
    end

    context 'when the feature is available', :click_house, :freeze_time do
      let(:from) { 5.days.ago }
      let(:to) { 1.day.ago }

      context 'with no selected fields' do
        let(:fields) { [] }

        it 'returns empty stats hash' do
          expect(service_response).to be_success
          expect(service_response.payload).to eq([])
        end
      end

      context 'with data' do
        let(:fields) { described_class::FIELDS }

        include_context 'with ai agent platform events'

        it 'returns AI usage events counts' do
          expect(service_response).to be_success

          expect(service_response.payload).to eq(expected_results)
        end
      end

      context 'when the date range spans a year boundary' do
        let(:fields) { described_class::FIELDS }
        let(:from) { Time.utc(2025, 12, 31) }
        let(:to) { Time.utc(2026, 1, 1) }

        before do
          events = [
            [1, 8, Time.utc(2025, 12, 31, 23, 59, 50)],
            [1, 9, Time.utc(2026, 1, 1, 0, 0, 10)],
            [1, 19, Time.utc(2026, 1, 1, 0, 1, 0)],
            [2, 8, Time.utc(2025, 12, 30, 12, 0, 0)],
            [2, 9, Time.utc(2026, 1, 1, 0, 0, 20)],
            [3, 8, Time.utc(2026, 1, 1, 0, 2, 0)],
            [3, 9, Time.utc(2026, 1, 1, 0, 2, 30)]
          ].map do |session_id, event, timestamp|
            {
              user_id: user1.id,
              traversal_path: container.traversal_path(with_organization: true),
              event: event,
              extras: { session_id: session_id, flow_type: 'chat', project_id: project.id,
                        environment: 'production' }.to_json,
              timestamp: timestamp
            }
          end

          clickhouse_fixture(:ai_usage_events, events)
        end

        it 'counts the sessions created in either year once and skips one created before the range' do
          expect(service_response.payload).to eq(
            [{ 'flow_type' => 'chat', 'sessions_count' => 2, 'user_id' => user1.id }]
          )
        end

        it 'reads only the partitions for the years in the range' do
          expect(ClickHouse::Client).to receive(:select).and_wrap_original do |original, query, database|
            expect(query.to_sql).to include('`session_year` BETWEEN 2025 AND 2026')
            original.call(query, database)
          end

          service_response
        end
      end

      context 'when a user has older sessions outside the date range' do
        let(:fields) { described_class::FIELDS }
        let(:from) { Time.utc(2026, 6, 10) }
        let(:to) { Time.utc(2026, 6, 14) }

        before do
          events = timestamps.each_with_index.map do |timestamp, index|
            {
              user_id: user1.id,
              traversal_path: container.traversal_path(with_organization: true),
              event: 8, # created
              extras: { session_id: index + 1, flow_type: 'chat', project_id: project.id,
                        environment: 'production' }.to_json,
              timestamp: timestamp
            }
          end

          clickhouse_fixture(:ai_usage_events, events)
        end

        shared_examples 'counts only the session created in the date range' do
          it 'counts only the session created in the date range' do
            expect(service_response.payload).to eq(
              [{ 'flow_type' => 'chat', 'sessions_count' => 1, 'user_id' => user1.id }]
            )
          end
        end

        context 'when the in-range session has the lowest session_id' do
          let(:timestamps) { [Time.utc(2026, 6, 12), Time.utc(2026, 3, 1), Time.utc(2026, 2, 1), Time.utc(2026, 1, 1)] }

          it_behaves_like 'counts only the session created in the date range'
        end

        context 'when the in-range session has the highest session_id' do
          let(:timestamps) { [Time.utc(2026, 1, 1), Time.utc(2026, 2, 1), Time.utc(2026, 3, 1), Time.utc(2026, 6, 12)] }

          it_behaves_like 'counts only the session created in the date range'
        end
      end
    end
  end

  context 'for group' do
    let_it_be(:container) { group }

    let(:expected_results) do
      [
        {
          'flow_type' => 'chat',
          'sessions_count' => 3,
          'user_id' => user1.id
        },
        {
          'flow_type' => 'fix_pipeline',
          'sessions_count' => 1,
          'user_id' => user1.id
        },
        {
          'flow_type' => 'code_review',
          'sessions_count' => 1,
          'user_id' => user2.id
        },
        {
          'flow_type' => 'fix_pipeline',
          'sessions_count' => 1,
          'user_id' => user2.id
        }
      ]
    end

    it_behaves_like 'common ai usage rate service'
  end

  context 'for project' do
    let_it_be(:container) { project.project_namespace.reload }

    let(:expected_results) do
      [
        {
          'flow_type' => 'code_review',
          'sessions_count' => 1,
          'user_id' => user2.id
        },
        {
          'flow_type' => 'fix_pipeline',
          'sessions_count' => 1,
          'user_id' => user2.id
        }
      ]
    end

    it_behaves_like 'common ai usage rate service'
  end
end
