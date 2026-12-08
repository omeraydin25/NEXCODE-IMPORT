# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Duo::TemplateProjectFileParser, feature_category: :dap_code_review do
  subject(:parser) { described_class.new }

  describe '#parse' do
    it 'requires a parse method' do
      expect { parser.parse(nil) }.to raise_error(Gitlab::AbstractMethodError)
    end
  end

  describe '#file_path' do
    it 'requires a file_path method' do
      expect { parser.file_path }.to raise_error(Gitlab::AbstractMethodError)
    end
  end

  describe '#pin_commit?' do
    it 'reads files at the branch by default' do
      expect(parser.pin_commit?).to be(false)
    end
  end

  describe '#merge' do
    it 'keeps the items of every layer by default' do
      expect(parser.merge(%w[group-a project-a])).to eq(%w[group-a project-a])
    end
  end

  describe '#invalid_file_message' do
    it 'requires an invalid_file_message method' do
      expect { parser.invalid_file_message }.to raise_error(Gitlab::AbstractMethodError)
    end
  end

  describe '#log_invalid_files' do
    let(:parser) do
      Class.new(described_class) do
        def self.name
          'ExampleParser'
        end

        def invalid_file_message
          'Skipping invalid example file'
        end
      end.new
    end

    let(:project) { build_stubbed(:project) }
    let(:template_project) { build_stubbed(:project) }
    let(:files) do
      [
        Gitlab::Duo::TemplateProjectResolver::SourceFile.new(
          layer: :group, project: template_project, ref: 'main', content: '', error: 'Invalid configuration format'
        ),
        Gitlab::Duo::TemplateProjectResolver::SourceFile.new(layer: :project, project: project, ref: 'main')
      ]
    end

    before do
      allow(Gitlab::AppJsonLogger).to receive(:warn)
    end

    it 'logs each file that failed to parse' do
      parser.log_invalid_files(project, files)

      expect(Gitlab::AppJsonLogger).to have_received(:warn).once.with(
        a_hash_including(
          Labkit::Fields::CLASS_NAME => 'ExampleParser',
          'message' => 'Skipping invalid example file',
          Labkit::Fields::GL_PROJECT_ID => project.id,
          Labkit::Fields::ERROR_MESSAGE => 'Invalid configuration format',
          'file_project_id' => template_project.id,
          'layer' => :group
        )
      )
    end
  end

  describe '#load_yaml' do
    let(:parser) do
      Class.new(described_class) do
        def parse(file)
          load_yaml(file.content)
        end
      end.new
    end

    let(:file) { Struct.new(:content).new(content) }

    subject(:parsed) { parser.parse(file) }

    context 'with a YAML hash' do
      let(:content) { "name: db\nfileFilters:\n  - db/**/*\n" }

      it 'returns the hash' do
        expect(parsed).to eq('name' => 'db', 'fileFilters' => ['db/**/*'])
      end
    end

    context 'with content that is not a YAML hash' do
      let(:content) { 'not a hash' }

      it 'raises a parse error' do
        expect { parsed }.to raise_error(described_class::ParseError, 'Invalid configuration format')
      end
    end

    context 'with invalid YAML' do
      let(:content) { 'a: [1' }

      it 'raises a parse error' do
        expect { parsed }.to raise_error(described_class::ParseError, /did not find expected ',' or '\]'/)
      end
    end
  end
end
