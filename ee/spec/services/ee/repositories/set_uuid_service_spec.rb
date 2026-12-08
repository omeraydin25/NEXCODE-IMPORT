# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Repositories::SetUuidService, feature_category: :gitaly do
  let_it_be_with_reload(:group_wiki_repository) { create(:group_wiki_repository) }
  let(:uuid) { SecureRandom.uuid }

  def execute(relative_path, uuid: self.uuid, storage: group_wiki_repository.shard_name)
    described_class.new(storage: storage, relative_path: relative_path, uuid: uuid).execute
  end

  it 'stores the uuid on a group wiki repository', :aggregate_failures do
    result = execute("#{group_wiki_repository.disk_path}.wiki.git")

    expect(result).to be_success
    expect(group_wiki_repository.reload.repository_uuid).to eq(uuid)
  end

  it 'finds nothing for a group path that is not a wiki' do
    expect(execute("#{group_wiki_repository.disk_path}.git").reason).to eq(:not_found)
  end

  it 'finds nothing on another storage' do
    create(:shard, name: 'other')

    expect(execute("#{group_wiki_repository.disk_path}.wiki.git", storage: 'other').reason).to eq(:not_found)
  end

  # GroupWiki#track_wiki_repository updates the row's shard in place.
  context 'when the group wiki moved to another storage' do
    let(:relative_path) { "#{group_wiki_repository.disk_path}.wiki.git" }

    before do
      create(:shard, name: 'other')
      execute(relative_path)
      group_wiki_repository.update!(shard_name: 'other')
    end

    it 'keeps the uuid for the destination' do
      expect(execute(relative_path, storage: 'other')).to be_success
    end

    it 'refuses a new uuid on the destination' do
      expect(execute(relative_path, uuid: SecureRandom.uuid, storage: 'other').reason).to eq(:uuid_mismatch)
    end
  end
end
