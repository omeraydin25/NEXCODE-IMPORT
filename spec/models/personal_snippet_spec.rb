# frozen_string_literal: true

require 'spec_helper'

RSpec.describe PersonalSnippet do
  describe 'validations' do
    it { is_expected.to validate_presence_of(:organization_id) }
  end

  describe '#embeddable?' do
    [
      { snippet: :public,   embeddable: true },
      { snippet: :internal, embeddable: false },
      { snippet: :private,  embeddable: false }
    ].each do |combination|
      it 'returns true when snippet is public' do
        snippet = build(:personal_snippet, combination[:snippet])

        expect(snippet.embeddable?).to eq(combination[:embeddable])
      end
    end
  end

  it_behaves_like 'model with repository' do
    let_it_be(:container) { create(:personal_snippet, :repository) }
    let(:stubbed_container) { build_stubbed(:personal_snippet) }
    let(:expected_full_path) { "snippets/#{container.id}" }
    let(:expected_web_url_path) { "-/snippets/#{container.id}" }
  end

  describe 'reference extraction context' do
    let_it_be_with_reload(:snippet) { create(:personal_snippet, description: 'hello') }

    it 'extracts references from a personal snippet in the context of its record' do
      expect_next_instance_of(Gitlab::ReferenceExtractor) do |extractor|
        allow(extractor).to receive(:analyze).and_call_original
        expect(extractor).to receive(:analyze).with(snippet.description, hash_including(record: snippet))
          .and_call_original
      end

      snippet.all_references(create(:user))
    end

    it 'extracts references from a note on a personal snippet in the context of the note' do
      note = create(:note_on_personal_snippet, noteable: snippet, note: 'hello')

      expect_next_instance_of(Gitlab::ReferenceExtractor) do |extractor|
        expect(extractor).to receive(:analyze).with(note.note, hash_including(record: note)).and_call_original
      end

      note.all_references(create(:user))
    end
  end

  describe '#parent_user' do
    it 'returns the snippet author' do
      snippet = build(:personal_snippet)

      expect(snippet.parent_user).to eq(snippet.author)
    end
  end

  describe '#uploads_sharding_key' do
    it 'returns organization_id' do
      organization = build_stubbed(:organization)
      snippet = build_stubbed(:personal_snippet, organization: organization)

      expect(snippet.uploads_sharding_key).to eq(organization_id: organization.id)
    end
  end
end
