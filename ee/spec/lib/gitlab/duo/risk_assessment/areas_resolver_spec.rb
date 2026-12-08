# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Duo::RiskAssessment::AreasResolver, feature_category: :dap_code_review do
  let(:project) { build_stubbed(:project) }
  let(:merge_request) { build_stubbed(:merge_request, target_project: project) }
  let(:modified_paths) { ['db/migrate/20261117000000_add_column.rb', 'app/assets/javascripts/app.js'] }
  let(:criteria_file) do
    Gitlab::Duo::TemplateProjectResolver::SourceFile.new(
      layer: :project, project: project, ref: 'main', commit_sha: 'a' * 40, content: ''
    )
  end

  let(:db) { area('db', ['db/**/*']) }
  let(:frontend) { area('frontend', ['app/assets/**/*']) }
  let(:docs) { area('docs', ['doc/**/*']) }
  let(:invalid) { area('scratch', ['tmp/**/*'], criteria: nil) }
  let(:areas) { [db, frontend, docs, invalid] }

  let(:template_project_resolver) { instance_double(Gitlab::Duo::TemplateProjectResolver) }

  subject(:result) { described_class.new(project).execute(merge_request) }

  def area(name, file_filters, criteria: 'low: anything.')
    Gitlab::Duo::RiskAssessment::Area.new(
      name: name, file_filters: file_filters, minimum_level: nil, criteria: criteria, layer: :project,
      project_id: project.id, commit_sha: 'a' * 40
    )
  end

  before do
    allow(merge_request).to receive(:modified_paths).with(fallback_on_overflow: true).and_return(modified_paths)
    allow(Gitlab::Duo::TemplateProjectResolver).to receive(:new).with(project).and_return(template_project_resolver)
    allow(template_project_resolver).to receive(:resolve)
      .with(an_instance_of(Gitlab::Duo::RiskAssessment::AreasParser))
      .and_return(Gitlab::Duo::TemplateProjectResolver::Resolution.new(files: [criteria_file], items: areas))
  end

  it 'returns the areas that match a changed file, every invalid area, and the criteria files', :aggregate_failures do
    expect(result.areas).to contain_exactly(db, frontend, invalid)
    expect(result.files).to contain_exactly(criteria_file)
  end

  context 'with a criteria file in the project repository' do
    let(:project) { create(:project, :empty_repo) }
    let!(:commit_sha) do
      project.repository.create_file(
        project.creator, Gitlab::Duo::RiskAssessment::AreasParser::FILE_PATH, <<~YAML,
          version: 1
          areas:
            - name: db
              fileFilters: ["db/**/*"]
              criteria: "high: any schema change."
            - name: docs
              fileFilters: ["doc/**/*"]
              criteria: "low: anything."
        YAML
        message: 'Add MR risk assessment criteria', branch_name: project.default_branch_or_main
      )
    end

    before do
      allow(Gitlab::Duo::TemplateProjectResolver).to receive(:new).and_call_original
    end

    it 'returns the matching areas with the commit of the criteria file', :aggregate_failures do
      expect(result.areas).to contain_exactly(
        have_attributes(name: 'db', layer: :project, project_id: project.id, commit_sha: commit_sha)
      )
      expect(result.files).to contain_exactly(have_attributes(layer: :project, commit_sha: commit_sha))
    end
  end

  context 'with no changed files' do
    let(:modified_paths) { [] }

    it 'returns nothing without reading the criteria', :aggregate_failures do
      expect(result).to have_attributes(areas: [], files: [])
      expect(template_project_resolver).not_to have_received(:resolve)
    end
  end

  context 'when content exclusion applies' do
    let(:file_exclusion_service) { instance_double(Ai::FileExclusionService) }

    before do
      allow(Ai::FileExclusionService).to receive(:new).with(project).and_return(file_exclusion_service)
      allow(file_exclusion_service).to receive(:execute).with(modified_paths).and_return(exclusion_response)
    end

    context 'when a changed file is excluded' do
      let(:exclusion_response) do
        ServiceResponse.success(payload: [
          { path: modified_paths.first, excluded: true },
          { path: modified_paths.second, excluded: false }
        ])
      end

      it 'drops the areas that match only excluded files' do
        expect(result.areas).to contain_exactly(frontend, invalid)
      end
    end

    context 'when the file exclusion service returns an error' do
      let(:exclusion_response) { ServiceResponse.error(message: 'Something went wrong') }

      it 'matches every changed file' do
        expect(result.areas).to contain_exactly(db, frontend, invalid)
      end
    end
  end
end
