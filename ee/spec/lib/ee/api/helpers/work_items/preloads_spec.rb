# frozen_string_literal: true

require 'spec_helper'

RSpec.describe API::Helpers::WorkItems::Preloads, feature_category: :portfolio_management do
  # `freeze: false` is required in this spec: the bare helper instance is a non-AR subject that
  # cannot be deep-frozen.
  let_it_be(:helper, freeze: false) { Class.new.include(API::Helpers).include(described_class).new }
  let_it_be(:user) { create(:user) }
  let_it_be(:start_date_source) { create(:work_item) }
  let_it_be(:due_date_source) { create(:work_item) }
  let_it_be(:epic) { create(:work_item, :epic) }
  let_it_be(:milestone) { create(:milestone) }
  let_it_be(:milestone_epic) { create(:work_item, :epic) }

  before_all do
    create(:work_items_dates_source, work_item: epic,
      start_date_sourcing_work_item: start_date_source, due_date_sourcing_work_item: due_date_source)
    create(:work_items_dates_source, work_item: milestone_epic,
      start_date_sourcing_milestone: milestone, due_date_sourcing_milestone: milestone)
  end

  before do
    allow(helper).to receive(:current_user).and_return(user)
  end

  describe '#read_authorization_subjects' do
    it 'returns the dates sourcing work items when the start and due date feature was requested' do
      expect(helper.read_authorization_subjects([epic], [], [:start_and_due_date]))
        .to contain_exactly(start_date_source, due_date_source)
    end

    it 'returns the dates sourcing milestones when the start and due date feature was requested' do
      expect(helper.read_authorization_subjects([milestone_epic], [], [:start_and_due_date]))
        .to contain_exactly(milestone, milestone)
    end

    it 'returns nothing unless the start and due date feature was requested' do
      expect(helper.read_authorization_subjects([epic, milestone_epic], [], [:labels])).to be_empty
    end
  end
end
