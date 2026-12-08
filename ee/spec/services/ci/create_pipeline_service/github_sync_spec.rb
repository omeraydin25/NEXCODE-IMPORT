# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ci::CreatePipelineService, :clean_gitlab_redis_cache, feature_category: :importers do # rubocop:disable RSpec/SpecFilePathFormat -- Per-feature specs for this service live in this directory
  let_it_be_with_reload(:project) { create(:project, :repository) }
  let_it_be(:developer) { create(:user, developer_of: project) }
  let_it_be(:reporter) { create(:user, reporter_of: project) }

  let(:user) { developer }
  let(:authority_state) { :provider_canonical }
  let(:ref) { 'master' }
  let(:service) { described_class.new(project, user, { ref: ref }) }
  let(:pipeline) { response.payload }

  let(:config) do
    <<~YAML
      job:
        script: echo "hello"
    YAML
  end

  subject(:response) { service.execute(:web) }

  before do
    stub_feature_flags(github_continuous_import_enforcement: true)
    stub_ci_pipeline_yaml_file(config)

    project.update!(import_type: 'github')
    create(:import_sync_repository, project: project, authority_state: authority_state)
    project.association(:import_sync_repository).reset
  end

  shared_examples 'a manually started pipeline on a synced project' do
    it 'creates the pipeline' do
      expect(response).to be_success
      expect(pipeline).to be_persisted
      expect(pipeline.ref).to eq(ref)
      expect(pipeline.source).to eq('web')
      expect(pipeline.builds.pluck(:name)).to contain_exactly('job')
    end
  end

  context 'when the project is read-only because GitHub updates are on' do
    it 'keeps the project read-only' do
      expect(Import::Sync::Projects::WritePolicy.read_only?(project)).to be(true)
    end

    context 'on an unprotected branch' do
      it_behaves_like 'a manually started pipeline on a synced project'
    end

    context 'on a tag' do
      let(:ref) { 'v1.0.0' }

      it_behaves_like 'a manually started pipeline on a synced project'

      it 'creates a tag pipeline' do
        expect(pipeline).to be_tag
      end
    end

    context 'on a branch only maintainers can push to' do
      before do
        create(:protected_branch, :maintainers_can_push, :maintainers_can_merge, project: project, name: 'master')
      end

      it 'does not create the pipeline for a developer' do
        expect(response).to be_error
        expect(pipeline).not_to be_persisted
        expect(pipeline.errors.full_messages).to include(/do not have sufficient permission to run a pipeline/)
      end

      context 'when the user is a maintainer' do
        let(:user) { create(:user, maintainer_of: project) }

        it_behaves_like 'a manually started pipeline on a synced project'
      end
    end

    context 'on a tag only maintainers can create' do
      let(:ref) { 'v1.0.0' }

      before do
        create(:protected_tag, :maintainers_can_create, project: project, name: 'v1.0.0')
      end

      it 'does not create the pipeline for a developer' do
        expect(response).to be_error
        expect(pipeline).not_to be_persisted
        expect(pipeline.errors.full_messages).to include(/do not have sufficient permission to run a pipeline/)
      end

      context 'when the user is a maintainer' do
        let(:user) { create(:user, maintainer_of: project) }

        it_behaves_like 'a manually started pipeline on a synced project'
      end
    end

    context 'when the pipeline is started by a schedule' do
      let(:schedule) { create(:ci_pipeline_schedule, project: project, owner: developer) }

      subject(:response) do
        service.execute(:schedule, save_on_errors: true, ignore_skip_ci: true, schedule: schedule)
      end

      it 'creates the pipeline' do
        expect(response).to be_success
        expect(pipeline).to be_persisted
        expect(pipeline.source).to eq('schedule')
      end

      context 'on a tag' do
        let(:ref) { 'v1.0.0' }

        it 'creates the pipeline' do
          expect(response).to be_success
          expect(pipeline).to be_persisted
        end
      end
    end

    context 'when the user cannot create pipelines' do
      let(:user) { reporter }

      it 'does not create the pipeline' do
        expect(response).to be_error
        expect(pipeline).not_to be_persisted
      end
    end

    context 'when the import is still in progress' do
      before do
        create(:import_state, :started, project: project)
        project.reload
      end

      it 'does not create the pipeline' do
        expect(response).to be_error
        expect(pipeline.errors.full_messages).to include(/before project import is complete/)
      end
    end
  end

  context 'when GitHub updates have stopped and the project is writable' do
    let(:authority_state) { :gitlab_canonical }

    it 'keeps the project writable' do
      expect(Import::Sync::Projects::WritePolicy.read_only?(project)).to be(false)
    end

    context 'on an unprotected branch' do
      it_behaves_like 'a manually started pipeline on a synced project'
    end

    context 'on a tag' do
      let(:ref) { 'v1.0.0' }

      it_behaves_like 'a manually started pipeline on a synced project'
    end
  end
end
