# frozen_string_literal: true

RSpec.shared_examples 'work items linked items blocking relationships' do
  let(:linked_item2) do
    if linked_item.project
      create(:work_item, project: linked_item.project)
    else
      create(:work_item, project: nil, namespace: linked_item.namespace, author: user)
    end
  end

  before do
    allow(License).to receive(:feature_available?).with(:blocked_work_items).and_return(true)
  end

  # Grouping by relationship type and the add form are covered by
  # ee/spec/frontend/integration/work_items/details/linked_items_spec.js.
  # Links are seeded rather than added through the form, which raced the widget load.
  it 'moves an item between relationship categories via drag-and-drop', :aggregate_failures do
    create(:work_item_link, source: work_item, target: linked_item, link_type: :blocks)
    create(:work_item_link, source: work_item, target: linked_item2, link_type: :relates_to)
    page.refresh

    within_testid('work-item-relationships') do
      expect(page).to have_css('[data-testid="work-item-linked-items-list"]', text: 'Blocking')
      expect(page).to have_css('[data-testid="work-item-linked-items-list"]', text: 'Related to')
    end

    # Widgets above this one change height as they load, which moves the list mid-drag.
    # Child items appears only once its allowed child types query returns, sometimes after
    # this list loads. Every caller's work item type has child types, so it always appears.
    expect(page).to have_testid('work-item-tree')
    expect(page).not_to have_css('.gl-skeleton-loader')

    from_item = find('[data-testid="work-item-linked-items-list"]', text: 'Blocking').find('li.linked-item')
    to_item = find('[data-testid="work-item-linked-items-list"]', text: 'Related to').find('li.linked-item')

    from_item.drag_to(to_item)

    within_testid('work-item-relationships') do
      expect(page).not_to have_css('h3', text: 'Blocking')
      expect(page).to have_css('h3', text: 'Related to')
      expect(page).to have_link(linked_item.title)
    end
  end
end
