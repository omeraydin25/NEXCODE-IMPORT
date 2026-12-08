# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Duo::CodeReview::CustomInstructionsParser, feature_category: :dap_code_review do
  using RSpec::Parameterized::TableSyntax

  let(:project) { build_stubbed(:project) }
  let(:content) do
    <<~YAML
      instructions:
        - name: "Models"
          instructions: "Check the models"
          fileFilters:
            - "app/models/**/*.rb"
            - "!app/models/concerns/**/*.rb"
        - name: "Everything"
          instructions: "Check everything"
    YAML
  end

  let(:file) do
    Gitlab::Duo::TemplateProjectResolver::SourceFile.new(
      layer: :project, project: project, ref: 'main', commit_sha: nil, content: content
    )
  end

  subject(:parser) { described_class.new }

  it 'reads the custom instructions file at the default branch', :aggregate_failures do
    expect(parser.file_path).to eq('.gitlab/duo/mr-review-instructions.yaml')
    expect(parser.invalid_file_message).to eq('Skipping invalid Duo Code Review custom instructions file')
    expect(parser.pin_commit?).to be(false)
  end

  describe '#parse' do
    subject(:instructions) { parser.parse(file) }

    it 'returns the instructions with their file filters and location', :aggregate_failures do
      location = Gitlab::Routing.url_helpers.project_blob_url(project, 'main/.gitlab/duo/mr-review-instructions.yaml')

      expect(instructions).to contain_exactly(
        have_attributes(
          name: 'Models', instructions: 'Check the models', include_patterns: ['app/models/**/*.rb'],
          exclude_patterns: ['app/models/concerns/**/*.rb'], location: location
        ),
        have_attributes(
          name: 'Everything', instructions: 'Check everything', include_patterns: [], exclude_patterns: [],
          location: location
        )
      )
    end

    context 'with invalid instructions' do
      let(:content) do
        <<~YAML
          instructions:
            - name: "Valid instruction"
              instructions: "Valid description"
            - name: "Missing instructions field"
            - instructions: "Missing name field"
            - name: ""
              instructions: "Blank name"
            - name: "Blank instructions"
              instructions: ""
            - rules: "Invalid"
        YAML
      end

      it 'returns only the valid instructions' do
        expect(instructions).to contain_exactly(have_attributes(name: 'Valid instruction'))
      end
    end

    context 'with an invalid file' do
      where(:content, :message) do
        'not a hash'               | 'Invalid configuration format'
        "a: [1"                    | /did not find expected ',' or '\]'/
        "other: 1"                 | "'instructions' must be a list"
        "instructions: not a list" | "'instructions' must be a list"
      end

      with_them do
        it 'raises a parse error' do
          expect { instructions }.to raise_error(described_class::ParseError, message)
        end
      end
    end
  end
end
