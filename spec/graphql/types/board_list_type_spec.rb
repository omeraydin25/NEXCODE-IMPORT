# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSchema.types['BoardList'], feature_category: :planning_views do
  include GraphqlHelpers
  include Gitlab::Graphql::Laziness

  specify { expect(described_class.graphql_name).to eq('BoardList') }

  it 'has specific fields' do
    expected_fields = %w[id title list_type position label issues_count issues]

    expect(described_class).to include_graphql_fields(*expected_fields)
  end

  describe 'issues field' do
    subject { described_class.fields['issues'] }

    it 'has a correct extension' do
      is_expected.to have_graphql_extension(Gitlab::Graphql::Board::IssuesConnectionExtension)
    end
  end

  describe 'issues_count' do
    let_it_be(:user) { create(:user) }
    let_it_be(:project) { create(:project) }
    let_it_be(:label) { create(:label, project: project) }
    let_it_be(:list) { create(:list, board: create(:board, project: project), label: label) }

    subject(:issues_count) { resolve_field(:issues_count, list, current_user: user) }

    before_all do
      project.add_guest(user)
      create_list(:labeled_issue, 2, project: project, labels: [label])
    end

    it 'counts the issues within the time limit' do
      expect(ApplicationRecord).to receive(:with_fast_read_statement_timeout).and_call_original

      expect(issues_count).to eq(2)
    end

    context 'when the count times out' do
      before do
        allow_next_instance_of(Boards::Issues::ListService) do |service|
          allow(service).to receive(:metadata).and_raise(ActiveRecord::QueryCanceled)
        end
      end

      it 'returns nil and logs the error' do
        expect(Gitlab::ErrorTracking).to receive(:log_exception).with(
          an_instance_of(ActiveRecord::QueryCanceled),
          hash_including(board_id: list.board_id, list_id: list.id, Labkit::Fields::GL_PROJECT_ID => project.id)
        )

        expect(issues_count).to be_nil
      end

      context 'when the board belongs to a group' do
        let_it_be(:group) { create(:group) }
        let_it_be(:group_label) { create(:group_label, group: group) }
        let_it_be(:group_list) { create(:list, board: create(:board, group: group), label: group_label) }

        subject(:issues_count) { resolve_field(:issues_count, group_list, current_user: user) }

        before_all do
          group.add_guest(user)
        end

        it 'logs the group ID' do
          expect(Gitlab::ErrorTracking).to receive(:log_exception).with(
            an_instance_of(ActiveRecord::QueryCanceled),
            hash_including(list_id: group_list.id, Labkit::Fields::GL_NAMESPACE_ID => group.id)
          )

          expect(issues_count).to be_nil
        end
      end
    end

    context 'when the board_list_count_time_limit feature flag is disabled' do
      before do
        stub_feature_flags(board_list_count_time_limit: false)
      end

      it 'counts the issues without the time limit' do
        expect(ApplicationRecord).not_to receive(:with_fast_read_statement_timeout)

        expect(issues_count).to eq(2)
      end
    end
  end

  describe 'title' do
    subject(:field) { described_class.fields['title'] }

    it 'preloads the label association' do
      a, b, c = create_list(:list, 3).map { |list| list.class.find(list.id) }

      baseline = ActiveRecord::QueryRecorder.new { force(resolve_field(field, a)) }

      expect do
        [resolve_field(field, b), resolve_field(field, c)].each { |result| force result }
      end.not_to exceed_query_limit(baseline)
    end
  end
end
