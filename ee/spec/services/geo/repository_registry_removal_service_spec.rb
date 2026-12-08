# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Geo::RepositoryRegistryRemovalService, feature_category: :geo_replication do
  include EE::GeoHelpers

  let(:snippet_repository_registry) { create(:geo_snippet_repository_registry) }
  let(:snippet_repository) { snippet_repository_registry.snippet_repository }
  let(:replicator) { snippet_repository.replicator }
  let(:params) do
    {
      full_path: snippet_repository.repository.full_path,
      repository_storage: snippet_repository.repository_storage,
      disk_path: snippet_repository.repository.disk_path
    }
  end

  subject(:service) { described_class.new(replicator, params) }

  describe '#execute' do
    before do
      service
      snippet_repository.destroy!
    end

    it 'removes registry record' do
      expect { service.execute }.to change { Geo::SnippetRepositoryRegistry.count }.by(-1)
    end

    it 'removes repository' do
      expect_next_instance_of(::Repositories::DestroyService) do |service|
        expect(service).to receive(:execute).and_return({ status: :success })
      end

      service.execute
    end
  end

  describe '#execute without delete event data', :geo do
    let(:second_storage) { 'test_second_storage' }
    let(:execute) { described_class.new(replicator, {}).execute }

    before do
      stub_secondary_site
    end

    def repository_exists?(disk_path, storage)
      Gitlab::Git::Repository.new(storage, "#{disk_path}.git", nil, nil).exists?
    end

    def existing_repositories
      disk_paths.select { |path| repository_exists?(path, storage) }
    end

    shared_examples 'removing derived repositories' do
      context 'when the model record is gone' do
        before do
          delete_model_record
        end

        it 'removes the repositories and the registry' do
          expect(existing_repositories).to match_array(disk_paths)

          expect { execute }.to change { registry_class.count }.by(-1)

          expect(existing_repositories).to be_empty
        end

        it 'logs only the repositories that were removed' do
          allow(Gitlab::Geo::Logger).to receive(:info)

          execute

          disk_paths.each do |path|
            expect(Gitlab::Geo::Logger).to have_received(:info)
              .with(hash_including(message: 'Repository removed', disk_path: path, repository_storage: storage))
          end
          expect(Gitlab::Geo::Logger).to have_received(:info)
            .with(hash_including(message: 'Repository removed')).exactly(disk_paths.size).times
        end

        context 'when removing a repository fails' do
          before do
            allow_next_instance_of(::Repositories::DestroyService) do |service|
              allow(service).to receive(:execute).and_return({ status: :error })
            end
          end

          it 'logs the error and does not raise' do
            expect(Gitlab::Geo::Logger).to receive(:error)
              .with(hash_including(message: "#{replicator.replicable_name} couldn't be destroyed"))
              .at_least(:once)

            expect { execute }.not_to raise_error
          end
        end

        context 'when the feature flag is disabled' do
          before do
            stub_feature_flags(geo_repository_removal_uses_derived_location: false)
          end

          it 'leaves the repositories in place and removes the registry' do
            expect { execute }.to change { registry_class.count }.by(-1)

            expect(existing_repositories).to match_array(disk_paths)
          end
        end
      end

      context 'when the model record still exists' do
        it 'leaves the repositories in place and removes the registry' do
          expect { execute }.to change { registry_class.count }.by(-1)

          expect(existing_repositories).to match_array(disk_paths)
        end
      end
    end

    context 'with a project registry' do
      let(:project) { create(:project, :empty_repo, :wiki_repo, :design_repo, repository_storage: second_storage) }

      let(:replicator) { project.replicator }
      let(:registry_class) { Geo::ProjectRepositoryRegistry }
      let(:storage) { second_storage }
      let(:disk_paths) { [project.disk_path, project.wiki.disk_path, project.design_management_repository.disk_path] }

      before do
        stub_storage_settings(second_storage => { 'gitaly_address' => "unix:#{GitalySetup.socket_path(:gitaly2)}" })
        create(:geo_project_repository_registry, project: project)
      end

      it_behaves_like 'removing derived repositories' do
        let(:delete_model_record) { Project.where(id: project.id).delete_all }
      end

      context 'when the model record is gone' do
        before do
          Project.where(id: project.id).delete_all
        end

        context 'when checking a shard raises a Gitaly error' do
          before do
            unreachable = instance_double(Gitlab::Git::Repository)
            allow(unreachable).to receive(:exists?).and_raise(GRPC::Unavailable)
            allow(Gitlab::Git::Repository).to receive(:new).and_call_original
            allow(Gitlab::Git::Repository).to receive(:new).with('default', anything, nil, nil).and_return(unreachable)
          end

          it 'removes the repositories on the other shards, logs the error and removes the registry' do
            expect(Gitlab::Geo::Logger).to receive(:error)
              .with(hash_including(message: "#{replicator.replicable_name} couldn't be destroyed",
                repository_storage: 'default'))
              .at_least(:once)

            expect { execute }.to change { registry_class.count }.by(-1)

            expect(existing_repositories).to be_empty
          end
        end

        context 'when removing a repository raises a Git error' do
          before do
            allow_next_instance_of(::Repositories::DestroyService) do |service|
              allow(service).to receive(:execute).and_raise(Gitlab::Git::CommandError)
            end
          end

          it 'logs the error and removes the registry' do
            expect(Gitlab::Geo::Logger).to receive(:error)
              .with(hash_including(message: "#{replicator.replicable_name} couldn't be destroyed",
                repository_storage: second_storage))
              .at_least(:once)

            expect { execute }.to change { registry_class.count }.by(-1)
          end
        end
      end
    end

    context 'with a snippet repository registry' do
      let(:snippet) { create(:project_snippet, :empty_repo) }
      let(:snippet_repository) { snippet.snippet_repository }
      let(:replicator) { snippet_repository.replicator }
      let(:registry_class) { Geo::SnippetRepositoryRegistry }
      let(:storage) { snippet_repository.repository_storage }
      let(:disk_paths) { [snippet.disk_path] }

      before do
        create(:geo_snippet_repository_registry, snippet_repository: snippet_repository)
      end

      it_behaves_like 'removing derived repositories' do
        let(:delete_model_record) { SnippetRepository.where(snippet_id: snippet.id).delete_all }
      end

      context 'when the site is not a secondary' do
        before do
          stub_primary_site
          SnippetRepository.where(snippet_id: snippet.id).delete_all
        end

        it 'removes only the registry and leaves the repository in place' do
          expect { execute }.to change { registry_class.count }.by(-1)

          expect(existing_repositories).to match_array(disk_paths)
        end
      end
    end

    context 'with a group wiki repository registry' do
      let(:group_wiki_repository) { create(:group_wiki_repository) }
      let(:replicator) { group_wiki_repository.replicator }
      let(:registry_class) { Geo::GroupWikiRepositoryRegistry }
      let(:storage) { group_wiki_repository.repository_storage }
      let(:disk_paths) { [group_wiki_repository.group.wiki.disk_path] }

      before do
        group_wiki_repository.create_wiki
        create(:geo_group_wiki_repository_registry, group_wiki_repository: group_wiki_repository)
      end

      it_behaves_like 'removing derived repositories' do
        let(:delete_model_record) { GroupWikiRepository.where(group_id: group_wiki_repository.group_id).delete_all }
      end
    end

    context 'with a project wiki repository registry' do
      let(:project) do
        create(:project, :empty_repo, :wiki_repo, wiki_repository: build(:project_wiki_repository, project: nil))
      end

      let(:wiki_repository) { project.wiki_repository }
      let(:replicator) { wiki_repository.replicator }
      let(:registry_class) { Geo::ProjectWikiRepositoryRegistry }

      before do
        create(:geo_project_wiki_repository_registry, project_wiki_repository: wiki_repository)
        Projects::WikiRepository.where(id: wiki_repository.id).delete_all
      end

      it 'removes only the registry' do
        expect { execute }.to change { registry_class.count }.by(-1)

        expect(repository_exists?(project.wiki.disk_path, project.repository_storage)).to be(true)
        expect(repository_exists?(project.disk_path, project.repository_storage)).to be(true)
      end
    end

    context 'with a design management repository registry' do
      let(:project) { create(:project, :empty_repo, :design_repo) }
      let(:design_repository) { project.design_management_repository }
      let(:replicator) { design_repository.replicator }
      let(:registry_class) { Geo::DesignManagementRepositoryRegistry }

      before do
        create(:geo_design_management_repository_registry, design_management_repository: design_repository)
        DesignManagement::Repository.where(id: design_repository.id).delete_all
      end

      it 'removes only the registry' do
        expect { execute }.to change { registry_class.count }.by(-1)

        expect(repository_exists?(design_repository.disk_path, project.repository_storage)).to be(true)
        expect(repository_exists?(project.disk_path, project.repository_storage)).to be(true)
      end
    end
  end

  describe '#execute with delete event data on a secondary', :geo do
    let(:snippet) { create(:project_snippet, :empty_repo) }
    let(:snippet_repository) { snippet.snippet_repository }
    let(:disk_path) { snippet.disk_path }
    let(:storage) { snippet_repository.repository_storage }

    before do
      stub_secondary_site
      create(:geo_snippet_repository_registry, snippet_repository: snippet_repository)
    end

    it 'removes the repository using the event data' do
      replicator = snippet_repository.replicator
      params = replicator.deleted_params
      SnippetRepository.where(snippet_id: snippet.id).delete_all

      expect { described_class.new(replicator, params).execute }
        .to change { Gitlab::Git::Repository.new(storage, "#{disk_path}.git", nil, nil).exists? }.from(true).to(false)
        .and change { Geo::SnippetRepositoryRegistry.count }.by(-1)
    end
  end
end
