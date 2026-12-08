# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Duo::CodeReview::CustomInstructionsResolver, feature_category: :dap_code_review do
  let(:project) { build_stubbed(:project) }
  let(:diff_paths) { ['app/models/user.rb', 'docs/architecture.md', 'app/frontend/user.ts'] }
  let(:diff_files) { diff_paths.map { |path| instance_double(Gitlab::Diff::File, file_path: path) } }
  let(:diffs) { instance_double(Gitlab::Diff::FileCollection::Base, diff_files: diff_files) }
  let(:merge_request) { instance_double(MergeRequest, diffs: diffs) }

  let(:models) { instruction('Models', ['app/models/**/*.rb'], ['app/models/concerns/**/*.rb']) }
  let(:frontend) { instruction('Frontend', ['**/*.ts']) }
  let(:built_docs) { instruction('Built docs', ['docs/build/**/*.md']) }
  let(:items) { [models, frontend, built_docs] }

  let(:template_project_resolver) { instance_double(Gitlab::Duo::TemplateProjectResolver) }

  subject(:instructions) { described_class.new(project).execute(merge_request) }

  def instruction(name, include_patterns, exclude_patterns = [])
    Gitlab::Duo::CodeReview::CustomInstruction.new(
      name: name, instructions: "#{name} description", include_patterns: include_patterns,
      exclude_patterns: exclude_patterns, location: 'location'
    )
  end

  before do
    allow(Gitlab::Duo::TemplateProjectResolver).to receive(:new).with(project).and_return(template_project_resolver)
    allow(template_project_resolver).to receive(:resolve)
      .with(an_instance_of(Gitlab::Duo::CodeReview::CustomInstructionsParser))
      .and_return(Gitlab::Duo::TemplateProjectResolver::Resolution.new(files: [], items: items))
  end

  it 'returns the instructions that match a changed file' do
    expect(instructions).to contain_exactly(models, frontend)
  end

  context 'with an instructions file in the project repository' do
    let(:project) do
      create(:project, :custom_repo, files: { '.gitlab/duo/mr-review-instructions.yaml' => <<~YAML })
        instructions:
          - name: "Models"
            instructions: "Check the models"
            fileFilters:
              - "app/models/**/*.rb"
          - name: "Docs"
            instructions: "Check the docs"
            fileFilters:
              - "doc/**/*.md"
      YAML
    end

    before do
      allow(Gitlab::Duo::TemplateProjectResolver).to receive(:new).and_call_original
    end

    it 'returns the matching instructions' do
      expect(instructions).to contain_exactly(have_attributes(name: 'Models'))
    end
  end

  context 'with an invalid instructions file' do
    let(:template_project) { build_stubbed(:project) }
    let(:valid_file) { source_file(:project, project) }
    let(:invalid_file) { source_file(:group, template_project, error: 'Invalid configuration format') }
    let(:files) { [invalid_file, valid_file] }

    def source_file(layer, project, error: nil)
      Gitlab::Duo::TemplateProjectResolver::SourceFile.new(
        layer: layer, project: project, ref: 'main', content: '', error: error
      )
    end

    before do
      allow(template_project_resolver).to receive(:resolve)
        .and_return(Gitlab::Duo::TemplateProjectResolver::Resolution.new(files: files, items: items))
      allow(Gitlab::AppJsonLogger).to receive(:warn)
    end

    it 'logs the invalid file and returns the other instructions', :aggregate_failures do
      expect(instructions).to contain_exactly(models, frontend)
      expect(Gitlab::AppJsonLogger).to have_received(:warn).once.with(
        a_hash_including(
          Labkit::Fields::CLASS_NAME => Gitlab::Duo::CodeReview::CustomInstructionsParser.name,
          'message' => 'Skipping invalid Duo Code Review custom instructions file',
          Labkit::Fields::GL_PROJECT_ID => project.id,
          Labkit::Fields::ERROR_MESSAGE => 'Invalid configuration format',
          'file_project_id' => template_project.id,
          'layer' => :group
        )
      )
    end

    context 'when no instructions remain' do
      let(:items) { [] }

      it 'still logs the invalid file' do
        instructions

        expect(Gitlab::AppJsonLogger).to have_received(:warn).once
      end
    end
  end

  context 'with no changed files' do
    let(:diff_paths) { [] }

    it 'returns nothing without reading the instructions', :aggregate_failures do
      expect(instructions).to be_empty
      expect(template_project_resolver).not_to have_received(:resolve)
    end
  end

  context 'with no instructions' do
    let(:items) { [] }

    it 'returns nothing without checking file exclusions', :aggregate_failures do
      expect(Ai::FileExclusionService).not_to receive(:new)
      expect(instructions).to be_empty
    end
  end

  context 'when some files are excluded by content exclusion' do
    let(:file_exclusion_service) { instance_double(Ai::FileExclusionService) }

    before do
      allow(Ai::FileExclusionService).to receive(:new).with(project).and_return(file_exclusion_service)
    end

    context 'when the file exclusion service returns an error' do
      before do
        allow(file_exclusion_service).to receive(:execute)
          .and_return(ServiceResponse.error(message: 'Something went wrong'))
      end

      it 'returns all instructions' do
        expect(instructions).to match_array(items)
      end
    end

    context 'when the only file that an instruction matches is excluded' do
      before do
        allow(file_exclusion_service).to receive(:execute)
          .and_return(ServiceResponse.success(payload: [
            { path: 'app/models/user.rb', excluded: true },
            { path: 'docs/architecture.md', excluded: false },
            { path: 'app/frontend/user.ts', excluded: false }
          ]))
      end

      it 'excludes that instruction' do
        expect(instructions).to contain_exactly(frontend)
      end
    end
  end
end
