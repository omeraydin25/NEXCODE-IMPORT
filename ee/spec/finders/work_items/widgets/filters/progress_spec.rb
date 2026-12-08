# frozen_string_literal: true

require 'spec_helper'

RSpec.describe WorkItems::Widgets::Filters::Progress, feature_category: :team_planning do
  describe '.filter' do
    let_it_be(:user) { create(:user) }
    let_it_be(:group) { create(:group, developers: user) }
    let_it_be(:subgroup) { create(:group, parent: group) }
    let_it_be(:project) { create(:project, group: subgroup) }
    let_it_be(:other_project) { create(:project, group: create(:group, developers: user)) }

    let_it_be(:low) { create(:work_item, :objective, project: project) }
    let_it_be(:mid) { create(:work_item, :key_result, project: project) }
    let_it_be(:high) { create(:work_item, :objective, project: project) }
    let_it_be(:without_progress) { create(:work_item, :objective, project: project) }
    let_it_be(:other_hierarchy) { create(:work_item, :objective, project: other_project) }

    let(:parent_params) { { project_id: project } }
    let(:progress_widget) { { greater_than_or_equal_to: 10, less_than_or_equal_to: 50 } }
    let(:params) do
      ::IssuesFinder::Params.new(parent_params.merge(progress_widget: progress_widget), user, WorkItem)
    end

    before_all do
      [[low, 10], [mid, 50], [high, 90], [other_hierarchy, 50]].each do |work_item, value|
        create(:progress, work_item: work_item, progress: value)
      end
    end

    subject(:filtered) { described_class.filter(WorkItem.all, params) }

    it 'returns work items with progress in the inclusive range' do
      expect(filtered).to contain_exactly(low, mid)
    end

    context 'with only a lower bound' do
      let(:progress_widget) { { greater_than_or_equal_to: 50 } }

      it { is_expected.to contain_exactly(mid, high) }
    end

    context 'with only an upper bound' do
      let(:progress_widget) { { less_than_or_equal_to: 10 } }

      it { is_expected.to contain_exactly(low) }
    end

    context 'without bounds' do
      let(:progress_widget) { {} }

      it 'does not filter' do
        expect(filtered).to contain_exactly(low, mid, high, without_progress, other_hierarchy)
      end
    end

    context 'when the parent is a subgroup' do
      let(:parent_params) { { group_id: subgroup } }
      let(:progress_widget) { { greater_than_or_equal_to: 50 } }

      it 'excludes progress records outside the root hierarchy' do
        expect(filtered).to contain_exactly(mid, high)
      end
    end

    context 'without a parent' do
      let(:parent_params) { {} }
      let(:progress_widget) { { greater_than_or_equal_to: 50, less_than_or_equal_to: 50 } }

      it 'does not scope by namespace' do
        expect(filtered).to contain_exactly(mid, other_hierarchy)
      end
    end
  end
end
