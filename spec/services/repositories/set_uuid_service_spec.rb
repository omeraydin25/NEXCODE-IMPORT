# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Repositories::SetUuidService, feature_category: :gitaly do
  let_it_be(:project) { create(:project) }
  let_it_be(:storage) { project.repository_storage }
  let_it_be_with_reload(:project_repository) do
    create(:project_repository, project: project, shard_name: storage, disk_path: project.disk_path)
  end

  let(:uuid) { SecureRandom.uuid }

  def execute(relative_path, uuid: self.uuid, storage: self.storage)
    described_class.new(storage: storage, relative_path: relative_path, uuid: uuid).execute
  end

  shared_examples 'stores the uuid on' do |record_name|
    it 'stores it', :aggregate_failures do
      result = execute(relative_path)
      record = public_send(record_name)

      expect(result).to be_success
      expect(record.reload.repository_uuid).to eq(uuid)
    end
  end

  context 'with a project repository' do
    let(:relative_path) { "#{project.disk_path}.git" }

    it_behaves_like 'stores the uuid on', :project_repository

    it 'succeeds again for the uuid already stored', :aggregate_failures do
      execute(relative_path)

      expect(execute(relative_path)).to be_success
      expect(project_repository.reload.repository_uuid).to eq(uuid)
    end

    it 'refuses a different uuid and returns the stored one', :aggregate_failures do
      execute(relative_path)

      result = execute(relative_path, uuid: SecureRandom.uuid)

      expect(result).to be_error
      expect(result.reason).to eq(:uuid_mismatch)
      expect(result.payload).to eq(repository_uuid: uuid)
      expect(project_repository.reload.repository_uuid).to eq(uuid)
    end

    it 'refuses a uuid another project repository holds', :aggregate_failures do
      other_project = create(:project)
      create(:project_repository, project: other_project, shard_name: storage, disk_path: other_project.disk_path,
        repository_uuid: uuid)

      result = execute(relative_path)

      expect(result.reason).to eq(:uuid_taken)
      expect(project_repository.reload.repository_uuid).to be_nil
    end

    it 'refuses a uuid a repository of another kind holds', :aggregate_failures do
      create(:snippet_repository, repository_uuid: uuid)

      result = execute(relative_path)

      expect(result.reason).to eq(:uuid_taken)
      expect(project_repository.reload.repository_uuid).to be_nil
    end

    context 'when another call races this one' do
      it 'refuses the uuid when another call stored a different one first', :aggregate_failures do
        other_uuid = SecureRandom.uuid
        allow_next_found_instance_of(ProjectRepository) do |record|
          allow(record).to receive(:fill_repository_uuid).and_wrap_original do |original, value|
            ProjectRepository.id_in(record.id).update_all(repository_uuid: other_uuid)
            original.call(value)
          end
        end

        result = execute(relative_path)

        expect(result.reason).to eq(:uuid_mismatch)
        expect(result.payload).to eq(repository_uuid: other_uuid)
      end

      it 'finds nothing when the row is deleted first' do
        allow_next_found_instance_of(ProjectRepository) do |record|
          allow(record).to receive(:fill_repository_uuid).and_wrap_original do |original, value|
            ProjectRepository.id_in(record.id).delete_all
            original.call(value)
          end
        end

        expect(execute(relative_path).reason).to eq(:not_found)
      end

      it 'refuses the uuid when another row took it first', :aggregate_failures do
        other_project = create(:project)
        create(:project_repository, project: other_project, shard_name: storage, disk_path: other_project.disk_path,
          repository_uuid: uuid)
        allow(ProjectRepository).to receive(:repository_uuid_taken?).and_return(false)

        # No assertion on the row: the unique violation aborts the spec's transaction.
        expect(execute(relative_path).reason).to eq(:uuid_taken)
      end

      it 'succeeds when another report of the same uuid stored it on this row first' do
        allow(ProjectRepository).to receive(:repository_uuid_taken?).and_wrap_original do |original, value|
          ProjectRepository.id_in(project_repository.id).update_all(repository_uuid: value)
          original.call(value)
        end

        expect(execute(relative_path)).to be_success
      end

      it 'refuses the uuid when another call stored a different one on this row first', :aggregate_failures do
        other_uuid = SecureRandom.uuid
        create(:snippet_repository, repository_uuid: uuid)
        allow(ProjectRepository).to receive(:repository_uuid_taken?).and_wrap_original do |original, value|
          ProjectRepository.id_in(project_repository.id).update_all(repository_uuid: other_uuid)
          original.call(value)
        end

        result = execute(relative_path)

        expect(result.reason).to eq(:uuid_mismatch)
        expect(result.payload).to eq(repository_uuid: other_uuid)
      end
    end

    it 'stores an upper case uuid in its canonical form' do
      execute(relative_path, uuid: uuid.upcase)

      expect(project_repository.reload.repository_uuid).to eq(uuid)
    end

    it 'finds nothing on another storage' do
      create(:shard, name: 'other')

      expect(execute(relative_path, storage: 'other').reason).to eq(:not_found)
    end

    it 'finds nothing on an unknown storage' do
      expect(execute(relative_path, storage: 'unknown').reason).to eq(:not_found)
    end

    # A storage move updates the row's shard in place (Project#track_project_repository), so the
    # uuid follows the repository and the destination has to report the one it had on the source.
    context 'when the repository moved to another storage' do
      before do
        create(:shard, name: 'other')
        execute(relative_path)
        project_repository.update!(shard_name: 'other')
      end

      it 'keeps the uuid for the destination', :aggregate_failures do
        expect(execute(relative_path, storage: 'other')).to be_success
        expect(project_repository.reload.repository_uuid).to eq(uuid)
      end

      it 'refuses a new uuid on the destination and returns the one it kept', :aggregate_failures do
        result = execute(relative_path, uuid: SecureRandom.uuid, storage: 'other')

        expect(result.reason).to eq(:uuid_mismatch)
        expect(result.payload).to eq(repository_uuid: uuid)
      end

      it 'finds nothing on the source' do
        expect(execute(relative_path).reason).to eq(:not_found)
      end
    end
  end

  context 'with a project wiki repository' do
    let_it_be(:wiki_repository) { create(:project_wiki_repository, project: project) }
    let(:relative_path) { "#{project.disk_path}.wiki.git" }

    it_behaves_like 'stores the uuid on', :wiki_repository

    it 'leaves the project repository alone' do
      execute(relative_path)

      expect(project_repository.reload.repository_uuid).to be_nil
    end
  end

  context 'with a design repository' do
    let_it_be(:design_repository) { create(:design_management_repository, project: project) }
    let(:relative_path) { "#{project.disk_path}.design.git" }

    it_behaves_like 'stores the uuid on', :design_repository
  end

  # A wiki or design repository has no storage of its own and moves with its project.
  context 'when a project wiki moved to another storage with its project' do
    let_it_be(:wiki_repository) { create(:project_wiki_repository, project: project) }
    let(:relative_path) { "#{project.disk_path}.wiki.git" }

    before do
      create(:shard, name: 'other')
      execute(relative_path)
      project_repository.update!(shard_name: 'other')
    end

    it 'keeps the uuid for the destination' do
      expect(execute(relative_path, storage: 'other')).to be_success
    end

    it 'refuses a new uuid on the destination' do
      expect(execute(relative_path, uuid: SecureRandom.uuid, storage: 'other').reason).to eq(:uuid_mismatch)
    end
  end

  context 'when the project has no wiki or design row yet' do
    let_it_be(:other_project) { create(:project) }

    before_all do
      create(:project_repository, project: other_project, shard_name: storage, disk_path: other_project.disk_path)
    end

    it 'finds nothing for the wiki' do
      expect(execute("#{other_project.disk_path}.wiki.git").reason).to eq(:not_found)
    end

    it 'finds nothing for the design repository' do
      expect(execute("#{other_project.disk_path}.design.git").reason).to eq(:not_found)
    end
  end

  context 'when no project has the path' do
    it 'finds nothing for a wiki path' do
      expect(execute('@hashed/no/such/project.wiki.git').reason).to eq(:not_found)
    end

    it 'finds nothing for a design path' do
      expect(execute('@hashed/no/such/project.design.git').reason).to eq(:not_found)
    end
  end

  # On legacy storage a project's path is its full path, so a project can be named like another
  # project's design repository.
  context 'with a project whose path ends like a design repository' do
    let_it_be(:design_named_project) { create(:project) }
    let_it_be_with_reload(:design_named_repository) do
      create(:project_repository, project: design_named_project, shard_name: storage,
        disk_path: "#{project.disk_path}.design")
    end

    let(:relative_path) { "#{project.disk_path}.design.git" }

    it_behaves_like 'stores the uuid on', :design_named_repository
  end

  context 'with a snippet repository' do
    let_it_be_with_reload(:snippet_repository) { create(:snippet_repository) }
    let(:storage) { snippet_repository.shard_name }
    let(:relative_path) { "#{snippet_repository.disk_path}.git" }

    it_behaves_like 'stores the uuid on', :snippet_repository

    # Snippet#track_snippet_repository updates the row's shard in place.
    context 'when the snippet moved to another storage' do
      before do
        create(:shard, name: 'other')
        execute(relative_path)
        snippet_repository.update!(shard_name: 'other')
      end

      it 'keeps the uuid for the destination' do
        expect(execute(relative_path, storage: 'other')).to be_success
      end

      it 'refuses a new uuid on the destination' do
        expect(execute(relative_path, uuid: SecureRandom.uuid, storage: 'other').reason).to eq(:uuid_mismatch)
      end
    end
  end

  context 'with a pool repository' do
    let_it_be_with_reload(:pool_repository) do
      create(:pool_repository, :without_project, organization: project.organization)
    end

    let(:storage) { pool_repository.shard_name }
    let(:relative_path) { "#{pool_repository.disk_path}.git" }

    it_behaves_like 'stores the uuid on', :pool_repository

    # A pool isn't moved: Projects::UpdateRepositoryStorageService copies it to a new row on the
    # destination with the same disk_path, and the source row stays for the projects still using it.
    context 'when a project move copied the pool to another storage' do
      let_it_be(:destination_pool) do
        create(:pool_repository, :without_project, organization: project.organization,
          shard: create(:shard, name: 'other'), disk_path: pool_repository.disk_path)
      end

      before do
        execute(relative_path)
      end

      it 'stores a new uuid on the destination', :aggregate_failures do
        new_uuid = SecureRandom.uuid

        expect(execute(relative_path, uuid: new_uuid, storage: 'other')).to be_success
        expect(destination_pool.reload.repository_uuid).to eq(new_uuid)
      end

      it "refuses the source's uuid on the destination" do
        expect(execute(relative_path, storage: 'other').reason).to eq(:uuid_taken)
      end
    end
  end

  it 'refuses a value that is not a uuid' do
    expect(execute("#{project.disk_path}.git", uuid: 'not-a-uuid').reason).to eq(:invalid_uuid)
  end

  it 'refuses the nil uuid', :aggregate_failures do
    result = execute("#{project.disk_path}.git", uuid: described_class::NIL_UUID)

    expect(result.reason).to eq(:invalid_uuid)
    expect(project_repository.reload.repository_uuid).to be_nil
  end

  # Each table only has its own unique index, so a table left out of uuid_models would let a uuid
  # held there be stored again elsewhere.
  it 'checks every table with a repository_uuid column' do
    tables = ApplicationRecord.connection.select_values(<<~SQL)
      SELECT table_name FROM information_schema.columns
      WHERE table_schema = current_schema() AND column_name = 'repository_uuid'
    SQL
    tables -= ['group_wiki_repositories'] unless Gitlab.ee?
    service = described_class.new(storage: storage, relative_path: 'unused', uuid: uuid)

    expect(service.send(:uuid_models).map(&:table_name)).to match_array(tables)
  end

  it 'finds nothing for a path Rails does not track' do
    expect(execute('@hashed/00/00/unknown.git').reason).to eq(:not_found)
  end
end
