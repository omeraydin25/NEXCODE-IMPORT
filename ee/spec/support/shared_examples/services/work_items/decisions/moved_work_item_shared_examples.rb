# frozen_string_literal: true

RSpec.shared_examples 'a decision service rejecting a moved work item' do
  before do
    moved_work_item.update!(moved_to: create(:work_item, project: moved_work_item.project))
  end

  it 'returns an error and changes no decisions', :aggregate_failures do
    rows_before = decision_rows(moved_work_item)

    expect(response).to be_error
    expect(response.message).to eq(
      s_('WorkItemDecisionLog|Decisions on a moved work item cannot be changed. Manage them on the new work item.')
    )
    expect(decision_rows(moved_work_item)).to eq(rows_before)
  end

  context 'when the user cannot write decisions' do
    let(:current_user) { guest }

    it 'returns the permission error, not the moved error' do
      expect(response.message).to eq(_('Operation not allowed'))
    end
  end

  def decision_rows(work_item)
    decisions = WorkItems::Decision.where(work_item_id: work_item.id).order(:id)
    options = WorkItems::DecisionOption.where(work_item_decision_id: decisions.select(:id)).order(:id)

    [decisions.map(&:attributes), options.map(&:attributes)]
  end
end
