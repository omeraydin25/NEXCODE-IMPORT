# frozen_string_literal: true

RSpec.shared_examples 'goes back to Value Streams page when `Cancel` link button is selected' do |value_stream_name|
  it 'goes back to Value Streams page when `Cancel` link button is selected' do
    click_cancel_button

    expect(page).to have_text(value_stream_name)
  end
end

RSpec.shared_examples 'create a value stream' do |custom_value_stream_name|
  before do
    toggle_value_stream_dropdown
    find_by_testid('create-value-stream-option').click
  end

  it 'can create a value stream' do
    save_value_stream(custom_value_stream_name)

    expect_successful_save(custom_value_stream_name)
  end

  it 'can create a value stream with only custom stages' do
    page.find(preset_selector).choose("Create without using a template")

    fill_in_custom_stage_fields
    save_value_stream(custom_value_stream_name)

    expect_successful_save(custom_value_stream_name)
  end

  it 'can create a value stream with a custom stage and hidden defaults' do
    add_custom_stage_to_form
    add_custom_label_stage_to_form

    # Hide some default stages
    click_action_button('hide', 5)
    click_action_button('hide', 3)
    click_action_button('hide', 1)

    save_value_stream(custom_value_stream_name)

    expect_successful_save(custom_value_stream_name)

    expect(path_nav_elem).to have_text("Cool custom stage - name")
  end

  it 'does not allow duplicate stage names' do
    add_custom_stage_to_form
    fill_in_custom_stage_fields "Stage 1"

    add_custom_stage_to_form
    fill_in_custom_stage_fields "Stage 1"

    save_value_stream(custom_value_stream_name)

    expect(page).to have_text _("Stage name already exists")

    # Remove the duplicate stage and add a new one
    click_action_button('remove', 7)
    add_custom_stage_to_form
    fill_in_custom_stage_fields "Stage 2"
    save_value_stream(custom_value_stream_name)

    expect_successful_save(custom_value_stream_name)
  end

  it_behaves_like 'goes back to Value Streams page when `Cancel` link button is selected', 'default'
end

RSpec.shared_examples 'update a value stream' do |custom_value_stream_name|
  before do
    create_custom_value_stream(custom_value_stream_name)
  end

  it 'can reorder stages' do
    expect(path_nav_stage_names_without_median).to eq(["Overview", "Issue", "Plan", "Code", "Test", "Review", "Staging", "Cool custom stage - name 7"])

    click_edit_button
    # Re-arrange a few stages
    page.all("[data-testid*='stage-action-move-down-']").first.click
    page.all("[data-testid*='stage-action-move-up-']").last.click

    click_save_value_stream_button
    wait_for_requests

    expect(path_nav_stage_names_without_median).to eq(["Overview", "Plan", "Issue", "Code", "Test", "Review", "Cool custom stage - name 7", "Staging"])
  end

  context 'updating' do
    before do
      click_edit_button
    end

    it 'can update the value stream name' do
      edited_name = "Edit new value stream"
      fill_in 'create-value-stream-name', with: edited_name

      click_save_value_stream_button
      wait_for_all_requests

      expect_successful_update(edited_name)
    end

    it 'can add and remove custom stages' do
      add_custom_stage_to_form
      add_custom_label_stage_to_form

      click_save_value_stream_button
      wait_for_all_requests

      expect(path_nav_elem).to have_text("Cool custom stage - name")

      click_edit_button

      # Delete the custom stages, delete the last one first since the list gets reordered after a deletion
      click_action_button('remove', 7)
      click_action_button('remove', 6)

      # re-order some stages
      page.all("[data-testid*='stage-action-move-down-']").first.click
      page.all("[data-testid*='stage-action-move-up-']").last.click

      click_save_value_stream_button
      wait_for_requests

      expect(path_nav_elem).not_to have_text("Cool custom stage - name")
    end

    it 'can hide and restore default stages' do
      click_action_button('hide', 5)
      click_action_button('hide', 4)
      click_action_button('hide', 3)

      click_save_value_stream_button
      wait_for_requests

      expect_successful_update(custom_value_stream_name)

      expect(path_nav_elem).not_to have_text("Staging")
      expect(path_nav_elem).not_to have_text("Review")
      expect(path_nav_elem).not_to have_text("Test")

      click_edit_button

      within(find_by_testid('vsa-hidden-stage', match: :first)) do
        click_button _('Restore stage')
      end

      click_save_value_stream_button
      wait_for_requests

      expect_successful_update(custom_value_stream_name)
      expect(path_nav_elem).to have_text("Test")
    end

    it_behaves_like 'goes back to Value Streams page when `Cancel` link button is selected', custom_value_stream_name
  end
end

RSpec.shared_examples 'delete a value stream' do |custom_value_stream_name|
  before do
    value_stream = create(:cycle_analytics_value_stream, name: custom_value_stream_name, namespace: group)
    create(:cycle_analytics_stage, value_stream: value_stream)

    select_group(group)
  end

  it 'can delete a value stream' do
    select_value_stream(custom_value_stream_name)

    toggle_value_stream_dropdown

    page.find_button(format(_('Delete %{name}'), name: custom_value_stream_name)).click
    page.find_button(_('Delete')).click
    wait_for_requests

    expect(page).to have_text(format(_("'%{name}' Value Stream deleted"), name: custom_value_stream_name))
  end
end
