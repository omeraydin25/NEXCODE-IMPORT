# frozen_string_literal: true

require 'spec_helper'

RSpec.shared_examples 'rich text editor - diagrams' do
  include RichTextEditorHelpers

  before do
    stub_feature_flags(wiki_collaborative_editing: false)
    refresh
  end

  def wiki_content_editor
    find(".wiki-form #{content_editor_testid}")
  end

  def switch_to_loaded_content_editor
    switch_to_content_editor

    expect(page).to have_css("#{content_editor_testid}[contenteditable='true']", text: wiki_page.content)
  end

  describe 'mermaid diagram', feature_category: :markdown do
    before do
      page.within('.wiki-form') do
        switch_to_loaded_content_editor

        type_in_content_editor [:end, :enter, :enter]
        type_in_content_editor '```mermaid '
        type_in_content_editor ['graph TD;', :enter, '  JohnDoe12 --> HelloWorld34']
      end
    end

    it 'renders and updates the diagram correctly in a sandboxed iframe' do
      iframe = wiki_content_editor.find('iframe')
      expect(iframe['src']).to match(%r{/-/sandbox/mermaid_v\d+})

      within_frame(iframe) do
        expect(page).to have_css('svg .nodes', text: 'JohnDoe12')
        expect(page).to have_css('svg .nodes', text: 'HelloWorld34')
      end

      expect(wiki_content_editor).to have_css('iframe') { |frame| frame['height'].to_i > 100 }

      wiki_content_editor.send_keys [:enter, '  JaneDoe34 --> HelloWorld56']

      within_frame(iframe) do
        expect(page).to have_css('svg .nodes', text: 'JaneDoe34')
        expect(page).to have_css('svg .nodes', text: 'HelloWorld56')
      end
    end

    it 'toggles the diagram when preview button is clicked' do
      find('[data-testid="preview-diagram"]').click

      expect(wiki_content_editor).not_to have_selector('iframe')

      find('[data-testid="preview-diagram"]').click

      iframe = wiki_content_editor.find('iframe')

      within_frame(iframe) do
        expect(page).to have_css('svg .nodes', text: 'JohnDoe12')
        expect(page).to have_css('svg .nodes', text: 'HelloWorld34')
      end
    end
  end

  describe 'drawio diagram', feature_category: :markdown do
    before do
      page.within('.wiki-form') do
        switch_to_loaded_content_editor

        click_attachment_button
      end
    end

    it 'displays correct media bubble menu with edit diagram button' do
      page.within('.wiki-form') do
        display_media_bubble_menu '[data-testid="content_editor_editablebox"] img[src]', 'diagram.drawio.svg'
      end

      expect_media_bubble_menu_to_be_visible

      click_edit_diagram_button

      expect_drawio_editor_is_opened
    end
  end
end
