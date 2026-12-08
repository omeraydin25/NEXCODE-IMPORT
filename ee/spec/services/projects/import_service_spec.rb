# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Projects::ImportService, feature_category: :importers do
  let_it_be_with_reload(:project) { create(:project) }
  let_it_be(:user) { project.creator }

  subject { described_class.new(project, user) }

  before do
    allow(project).to receive(:lfs_enabled?).and_return(true)
    project.import_url = Project::UNKNOWN_IMPORT_URL
  end

  context 'when imported in to a group' do
    let_it_be(:group) { create(:group) }
    let_it_be_with_reload(:project) { create(:project, group: group) }

    context 'when audit_events is licensed' do
      before do
        stub_licensed_features(audit_events: true)
      end

      it 'does audit' do
        expect(::Gitlab::Audit::Auditor).to receive(:audit).with(
          hash_including(name: 'project_imported')
        ).and_call_original

        expect { subject.execute }.to change { AuditEventReader.count }.by(1)
      end
    end

    context 'when audit_events is unlicensed' do
      before do
        allow(group).to receive(:feature_available?).and_return(false)
        stub_licensed_features(audit_events: false)
      end

      it 'does not audit' do
        expect { subject.execute }.not_to change { AuditEventReader.count }
      end
    end
  end

  context 'when not imported in to a group' do
    let_it_be_with_reload(:project) { create(:project) }

    context 'when audit_events is licensed' do
      before do
        stub_licensed_features(audit_events: true)
      end

      it 'does not audit' do
        expect { subject.execute }.not_to change { AuditEventReader.count }
      end
    end

    context 'when audit_events is unlicensed' do
      before do
        stub_licensed_features(audit_events: false)
      end

      it 'does not audit' do
        expect { subject.execute }.not_to change { AuditEventReader.count }
      end
    end
  end

  it 'validates repository size' do
    expect_next_instance_of(::Import::ValidateRepositorySizeService, project) do |service|
      expect(service).to receive(:execute)
    end

    subject.execute
  end

  context 'when the project is a pull mirror and the git import source is disabled #security' do
    let_it_be_with_reload(:project) { create(:project, :mirror) }

    before do
      stub_application_setting(import_sources: ['gitlab_project'])
      project.import_url = 'https://github.com/vim/vim.git'
      allow(project.repository).to receive(:import_repository).and_return(true)
      allow_next_instance_of(Projects::LfsPointers::LfsImportService) do |service|
        allow(service).to receive(:execute).and_return(status: :success)
      end
    end

    context 'when pull mirroring is licensed and available' do
      before do
        stub_licensed_features(repository_mirrors: true)
        stub_application_setting(mirror_available: true)
      end

      it 'imports the repository' do
        expect(project.repository).to receive(:import_repository)

        expect(subject.execute[:status]).to eq(:success)
      end
    end

    context 'when pull mirroring is unavailable' do
      where(:licensed, :mirror_available) do
        [[false, true], [true, false]]
      end

      with_them do
        before do
          stub_licensed_features(repository_mirrors: licensed)
          stub_application_setting(mirror_available: mirror_available)
        end

        it 'fails as a disabled git import' do
          expect(project.repository).not_to receive(:import_repository)

          result = subject.execute

          expect(result[:status]).to eq(:error)
          expect(result[:message]).to include('git import source is disabled')
        end
      end
    end
  end
end
