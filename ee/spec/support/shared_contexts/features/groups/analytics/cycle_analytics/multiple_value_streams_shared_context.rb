# frozen_string_literal: true

RSpec.shared_context 'with multiple value streams helpers' do
  let(:preset_selector) { '[data-testid="vsa-preset-selector"]' }

  def path_nav_elem
    find_by_testid('vsa-path-navigation')
  end

  def click_action_button(action, index)
    find_by_testid("stage-action-#{action}-#{index}").click
  end

  def click_edit_button
    click_link_or_button _('Edit')
    wait_for_requests
  end

  def click_cancel_button
    click_link _('Cancel')
    wait_for_requests
  end

  def expect_successful_save(value_stream_name)
    expect(find_by_testid('dropdown-value-streams')).to have_text(value_stream_name)
    expect(page).to have_text(format(_("'%{name}' Value Stream has been successfully created."),
      name: value_stream_name))
  end

  def expect_successful_update(value_stream_name)
    expect(page).to have_text(format(_("'%{name}' Value Stream has been successfully saved."), name: value_stream_name))
  end
end
