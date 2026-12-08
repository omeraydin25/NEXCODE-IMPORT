# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Analytics::AiAnalytics::DuoChatUsageService, feature_category: :value_stream_management do
  subject(:service_response) do
    described_class.new(current_user, namespace: container, from: from, to: to).execute
  end

  let_it_be(:group) { create(:group) }
  let_it_be(:subgroup) { create(:group, parent: group) }
  let_it_be(:project) { create(:project, group: subgroup) }
  let_it_be(:project_namespace) { project.project_namespace.reload }
  let_it_be(:user1) { create(:user, developer_of: group) }
  let_it_be(:user2) { create(:user, developer_of: subgroup) }
  let_it_be(:user3) { create(:user, developer_of: group) }
  let_it_be(:late_contributor) { create(:user, developer_of: group) }
  let_it_be(:not_contributor_1) { create(:user) }
  let_it_be(:not_contributor_2) { create(:user) }

  let(:current_user) { user1 }
  let(:from) { Time.current }
  let(:to) { Time.current }

  before do
    allow(Gitlab::ClickHouse).to receive(:enabled_for_analytics?).and_return(true)
  end

  shared_examples 'common chat usage service' do |siphon_enabled|
    # This shared examples requires the following variables
    # :expected_results
    before do
      allow(Gitlab::ClickHouse).to receive(:siphon_enabled?).and_return(siphon_enabled)
    end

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
      let(:from) { 14.days.ago }
      let(:to) { 1.day.ago }

      context 'without data' do
        it 'returns 0' do
          expect(service_response).to be_success
          expect(service_response.payload).to eq({
            contributors_count: 0,
            duo_chat_contributors_count: 0
          })
        end
      end

      context 'with only few fields selected' do
        it 'returns only selected fields' do
          response = described_class.new(current_user,
            namespace: container,
            from: from,
            to: to,
            fields: %i[duo_chat_contributors_count foo]).execute

          expect(response.payload).to match(duo_chat_contributors_count: 0)
        end
      end

      context 'with no selected fields' do
        it 'returns empty stats hash' do
          response = described_class.new(current_user,
            namespace: container,
            from: from,
            to: to,
            fields: []).execute

          expect(response).to be_success
          expect(response.payload).to eq({})
        end
      end

      context 'with data' do
        before do
          clickhouse_fixture(:ai_usage_events, [
            { user_id: user1.id, traversal_path: group.traversal_path(with_organization: true), event: 6,
              timestamp: to - 3.days },
            { user_id: user1.id, traversal_path: group.traversal_path(with_organization: true), event: 6,
              timestamp: to - 4.days },
            { user_id: user2.id, traversal_path: project_namespace.traversal_path(with_organization: true), event: 6,
              timestamp: to - 2.days },
            { user_id: user2.id, traversal_path: project_namespace.traversal_path(with_organization: true), event: 6,
              timestamp: to - 2.days },
            # User is not contributor, included only when use_duo_chat_namespace_path_filter flag is enabled
            { user_id: not_contributor_1.id, traversal_path: project_namespace.traversal_path(with_organization: true),
              event: 6, timestamp: to - 2.days },
            { user_id: not_contributor_2.id, traversal_path: group.traversal_path(with_organization: true), event: 6,
              timestamp: to - 1.day },
            # Not Duo Chat event
            { user_id: user2.id, traversal_path: project_namespace.traversal_path(with_organization: true), event: 1,
              timestamp: to - 2.days },
            # out of timeframe
            { user_id: user3.id, traversal_path: project_namespace.traversal_path(with_organization: true), event: 6,
              timestamp: to + 2.days },
            # out of timeframe
            { user_id: user3.id, traversal_path: project_namespace.traversal_path(with_organization: true), event: 6,
              timestamp: from - 2.days }
          ])

          insert_events_into_click_house([
            build_stubbed(:event, :commented, project: project, author: user1, created_at: to - 1.day),
            build_stubbed(:event, :commented, project: project, author: user1, created_at: to - 2.days),
            build_stubbed(:event, :commented, project: project, author: user2, created_at: to - 1.day),
            build_stubbed(:event, :commented, project: project, author: user3, created_at: to - 1.day)
          ])
        end

        it 'returns matched contributors duo chat usage stats' do
          expect(service_response).to be_success

          expect(service_response.payload).to match(expected_results)
        end

        context 'when a contribution is created at the end of the last day' do
          before do
            insert_events_into_click_house([
              build_stubbed(:event, :commented, project: project, author: late_contributor, created_at: to.end_of_day)
            ])
          end

          it 'counts the contributor' do
            expect(service_response.payload[:contributors_count]).to eq(expected_results[:contributors_count] + 1)
          end
        end
      end
    end
  end

  it_behaves_like 'a reader that surfaces a failed Siphon probe' do
    let(:container) { group }
    let(:call_reader) { service_response }
  end

  context 'when use_duo_chat_namespace_path_filter feature flag is disabled' do
    let(:expected_results) do
      {
        contributors_count: 3,
        duo_chat_contributors_count: 2
      }
    end

    before do
      stub_feature_flags(use_duo_chat_namespace_path_filter: false)
    end

    context 'for group' do
      let_it_be(:container) { group }

      it_behaves_like 'common chat usage service', true

      context 'when Siphon does not replicate events' do
        it_behaves_like 'common chat usage service', false
      end
    end

    context 'for project' do
      let_it_be(:container) { project.project_namespace.reload }

      it_behaves_like 'common chat usage service', true

      context 'when Siphon does not replicate events' do
        it_behaves_like 'common chat usage service', false
      end
    end
  end

  context 'when use_duo_chat_namespace_path_filter feature flag is enabled' do
    before do
      stub_feature_flags(use_duo_chat_namespace_path_filter: true)
    end

    context 'for group' do
      let_it_be(:container) { group }

      let(:expected_results) do
        {
          contributors_count: 3,
          duo_chat_contributors_count: 4
        }
      end

      it_behaves_like 'common chat usage service', true

      context 'when Siphon does not replicate events' do
        it_behaves_like 'common chat usage service', false
      end
    end

    context 'for project' do
      let_it_be(:container) { project.project_namespace.reload }

      let(:expected_results) do
        {
          contributors_count: 3,
          duo_chat_contributors_count: 2
        }
      end

      it_behaves_like 'common chat usage service', true

      context 'when Siphon does not replicate events' do
        it_behaves_like 'common chat usage service', false
      end
    end
  end
end
