# frozen_string_literal: true

require 'spec_helper'
require './keeps/remove_duplicated_indexes'
require './keeps/helpers/groups'

RSpec.describe Keeps::RemoveDuplicatedIndexes, feature_category: :database do
  subject(:keep) { described_class.new }

  let(:index_struct) { Database::DuplicateIndexes::BTREE_INDEX_STRUCT }
  let(:column) { { name: 'id', order: :asc } }
  let(:index_a) { index_struct.new('index_a', [column], false, nil) }
  let(:index_b) { index_struct.new('index_b', [column], false, nil) }
  let(:covering_index) { index_struct.new('covering_index', [column], true, nil) }
  let(:groups_helper) { instance_double(Keeps::Helpers::Groups) }
  let(:test_connection) { instance_double(ActiveRecord::ConnectionAdapters::PostgreSQLAdapter, tables: []) }
  let(:test_pool) { double(connection: test_connection) }

  before do
    allow(Gitlab::Application).to receive(:load_tasks)
    allow(Gitlab::Housekeeper::Shell).to receive(:execute)
    allow(ApplicationRecord.connection_handler).to receive(:clear_all_connections!)
    allow(ActiveRecord::Base).to receive(:establish_connection).and_return(test_pool)
    allow(Keeps::Helpers::Groups).to receive(:instance).and_return(groups_helper)
    allow(groups_helper).to receive_messages(pick_reviewer_for_feature_category: 'reviewer',
      labels_for_feature_category: [])
  end

  describe '#make_change!' do
    let(:change) do
      Gitlab::Housekeeper::Change.new.tap do |change|
        change.identifiers = [described_class.name.demodulize, 'users']
        change.context = { table_name: 'users', indexes: { index_a => [covering_index], index_b => [covering_index] } }
      end
    end

    before do
      allow(keep).to receive(:update_duplicated_indexes_file).with('users')
      allow(keep).to receive(:generate_migration_file).with('users', index_a).and_return(%w[drop_a.rb 1])
      allow(keep).to receive(:generate_migration_file).with('users', index_b).and_return(%w[drop_b.rb 2])
    end

    it 'generates one migration per index to drop' do
      expect(keep.make_change!(change).changed_files).to eq([
        'drop_a.rb', 'db/schema_migrations/1', described_class::DUPLICATED_INDEXES_FILE,
        'drop_b.rb', 'db/schema_migrations/2', described_class::DUPLICATED_INDEXES_FILE,
        'db/structure.sql'
      ])
    end
  end
end
