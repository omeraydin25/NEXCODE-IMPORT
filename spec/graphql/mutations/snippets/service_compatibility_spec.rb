# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Mutations::Snippets::ServiceCompatibility, feature_category: :source_code_management do
  subject(:compat) { klass.new }

  let(:klass) do
    Class.new do
      include Mutations::Snippets::ServiceCompatibility
    end
  end

  describe '#convert_blob_actions_to_snippet_actions!' do
    let(:args) { { blob_actions: [blob_action] } }
    let(:file_content) { "# café ☃\n" }
    let(:tempfile) do
      Tempfile.new('snippet-upload', binmode: true).tap { |file| file.write(file_content) && file.flush }
    end

    let(:content_file) { UploadedFile.new(tempfile.path) }
    let(:blob_action) { { action: :create, file_path: 'uploaded.md', content_file: content_file } }

    after do
      tempfile.close!
    end

    it 'replaces content_file with its content as UTF-8', :aggregate_failures do
      compat.convert_blob_actions_to_snippet_actions!(args)

      action = args[:snippet_actions].first

      expect(args).not_to have_key(:blob_actions)
      expect(action).to eq(action: :create, file_path: 'uploaded.md', content: file_content)
      expect(action[:content].encoding).to eq(Encoding::UTF_8)
    end

    context 'when the action has content instead of content_file' do
      let(:blob_action) { { action: :create, file_path: 'inline.txt', content: 'inline content' } }

      it 'leaves the action unchanged' do
        compat.convert_blob_actions_to_snippet_actions!(args)

        expect(args[:snippet_actions]).to eq([blob_action])
      end
    end

    context 'when blob_actions is not given' do
      let(:args) { {} }

      it 'sets snippet_actions to nil' do
        compat.convert_blob_actions_to_snippet_actions!(args)

        expect(args).to eq(snippet_actions: nil)
      end
    end

    context 'when content_file is not valid UTF-8' do
      let(:file_content) { "caf\xE9".b }

      it 'raises a GraphQL argument error' do
        expect { compat.convert_blob_actions_to_snippet_actions!(args) }
          .to raise_error(Gitlab::Graphql::Errors::ArgumentError, 'contentFile must be UTF-8 encoded')
      end
    end

    context 'when content_file exceeds snippet_size_limit' do
      before do
        allow(Gitlab::CurrentSettings).to receive(:snippet_size_limit).and_return(file_content.bytesize - 1)
      end

      it 'raises a GraphQL argument error without reading the file', :aggregate_failures do
        expect(content_file).not_to receive(:read)

        expect { compat.convert_blob_actions_to_snippet_actions!(args) }
          .to raise_error(Gitlab::Graphql::Errors::ArgumentError,
            /content is too long \(.+\)\. The maximum size is .+\./)
      end
    end
  end
end
