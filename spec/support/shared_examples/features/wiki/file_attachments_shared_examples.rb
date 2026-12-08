# frozen_string_literal: true

# Requires a context containing:
#   wiki

RSpec.shared_examples 'wiki file attachments' do
  include DropzoneHelper

  context 'uploading attachments', :js do
    def attach_with_dropzone(wait = false)
      dropzone_file([Rails.root.join('spec', 'fixtures', 'dk.png')], 0, wait)
    end

    context 'uploading is complete' do
      it 'the links point to the wiki root url' do
        attach_with_dropzone(true)
        wait_for_requests

        page.find('.wiki-form').click_button("Preview")

        expect(page).to have_css("a.no-attachment-icon[href$='dk.png']")
        expect(page).to have_css("a.no-attachment-icon img[src$='dk.png']")

        file_path = page.find('input[name="files[]"]', visible: :hidden).value
        link = page.find('a.no-attachment-icon')['href']
        img_link = page.find('a.no-attachment-icon img')['src']

        expect(link).to eq img_link
        expect(URI.parse(link).path).to eq File.join(wiki.wiki_base_path, file_path)
      end

      it_behaves_like 'wiki file attachment saved to the repository'
    end
  end
end

RSpec.shared_examples 'wiki file attachment saved to the repository' do
  include DropzoneHelper

  it 'the file has been added to the wiki repository', :js do
    expect do
      dropzone_file([Rails.root.join('spec', 'fixtures', 'dk.png')], 0, true)
      wait_for_requests
    end.to change { wiki.repository.ls_files('HEAD').count }.by(1)

    file_path = page.find('input[name="files[]"]', visible: :hidden).value

    expect(wiki.find_file(file_path, 'HEAD').path).not_to be_nil
  end
end
