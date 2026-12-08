# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Users::UpdateTodoCountCacheService, feature_category: :notifications do
  describe '#execute' do
    let_it_be(:user1) { create(:user) }
    let_it_be(:user2) { create(:user) }

    let_it_be(:todo1) { create(:todo, user: user1, state: :done) }
    let_it_be(:todo2) { create(:todo, user: user1, state: :done) }
    let_it_be(:todo3) { create(:todo, user: user1, state: :pending) }
    let_it_be(:todo4) { create(:todo, user: user2, state: :done) }
    let_it_be(:todo5) { create(:todo, user: user2, state: :pending) }
    let_it_be(:todo6) { create(:todo, user: user2, state: :pending) }

    def execute_all
      described_class.new([user1.id, user2.id]).execute
    end

    def execute_single
      described_class.new([user1.id]).execute
    end

    it 'updates the todos_counts for users', :use_clean_rails_memory_store_caching do
      Rails.cache.write(['users', user1.id, 'todos_pending_count'], 0)
      Rails.cache.write(['users', user2.id, 'todos_pending_count'], 0)

      expect { execute_all }
        .to change { user1.todos_pending_count }.from(0).to(1)
        .and change { user2.todos_pending_count }.from(0).to(2)

      Todo.delete_all

      expect { execute_all }
        .to change { user1.todos_pending_count }.from(1).to(0)
        .and change { user2.todos_pending_count }.from(2).to(0)
    end

    it 'avoids N+1 queries' do
      control = ActiveRecord::QueryRecorder.new { execute_single }

      expect { execute_all }.not_to exceed_query_limit(control)
    end

    it 'executes one users query per run and one query per batch of users ' \
      'when the data_isolation feature flag is disabled', :aggregate_failures do
      stub_feature_flags(data_isolation: false)
      stub_const("#{described_class}::QUERY_BATCH_SIZE", 1)

      # The users query finds the Organization keys to delete, so they can't go stale while the flag is off
      expect(ActiveRecord::QueryRecorder.new { execute_single }.count).to eq(2)
      expect(ActiveRecord::QueryRecorder.new { execute_all }.count).to eq(3)
    end

    it 'skips the users query for User records when the data_isolation feature flag is disabled', :aggregate_failures do
      stub_feature_flags(data_isolation: false)
      stub_const("#{described_class}::QUERY_BATCH_SIZE", 1)

      expect(ActiveRecord::QueryRecorder.new { described_class.new([user1]).execute }.count).to eq(1)

      recorder = ActiveRecord::QueryRecorder.new { described_class.new([user1, user2]).execute }

      expect(recorder.log.grep(/FROM "users"/)).to be_empty
      expect(recorder.count).to eq(2)
    end

    context 'with a user from an isolated Organization in the batch' do
      let_it_be(:isolated_user) { create(:user, organization: create(:organization, :isolated)) }

      it 'adds the users, isolation and scoped count queries', :aggregate_failures do
        recorder = ActiveRecord::QueryRecorder.new { described_class.new([isolated_user.id, user1.id]).execute }

        expect(recorder.log.grep(/\ASELECT "users"\."id", "users"\."organization_id" FROM "users"/).size).to eq(1)
        expect(recorder.log.grep(/FROM "organization_isolations"/).size).to eq(1)
        expect(recorder.count).to eq(4)
      end

      it 'looks up the users once, not once per batch', :aggregate_failures do
        stub_const("#{described_class}::QUERY_BATCH_SIZE", 1)

        recorder = ActiveRecord::QueryRecorder.new do
          described_class.new([isolated_user.id, user1.id, user2.id]).execute
        end

        expect(recorder.log.grep(/\ASELECT "users"\."id", "users"\."organization_id" FROM "users"/).size).to eq(1)
        expect(recorder.log.grep(/FROM "organization_isolations"/).size).to eq(1)
        expect(recorder.count).to eq(6)
      end

      it 'skips the users query for User records', :aggregate_failures do
        stub_const("#{described_class}::QUERY_BATCH_SIZE", 1)

        recorder = ActiveRecord::QueryRecorder.new do
          described_class.new([isolated_user, user1, user2]).execute
        end

        expect(recorder.log.grep(/FROM "users"/)).to be_empty
        expect(recorder.log.grep(/FROM "organization_isolations"/).size).to eq(1)
        expect(recorder.count).to eq(5)
      end

      it 'looks up only the bare User IDs', :aggregate_failures do
        recorder = ActiveRecord::QueryRecorder.new do
          described_class.new([isolated_user, user1.id]).execute
        end

        expect(recorder.log.grep(/\ASELECT "users"\."id", "users"\."organization_id" FROM "users"/).size).to eq(1)
        expect(recorder.count).to eq(4)
      end
    end

    it 'sets the correct cache expire time' do
      expect(Rails.cache).to receive(:write)
        .with(['users', user1.id, anything], anything, expires_in: User::COUNT_CACHE_VALIDITY_PERIOD)
        .once

      execute_single
    end

    context 'with organization isolation', :use_clean_rails_memory_store_caching do
      let(:legacy_key) { ['users', todos_user.id, 'todos_pending_count'] }
      let(:isolated_key) { ['users', todos_user.id, 'todos_pending_count', organization_a.id] }

      context 'when the home Organization is isolated' do
        include_context 'with to-dos in two organizations', isolated: true

        it 'writes the Organization count under the isolated key', :aggregate_failures do
          described_class.new([todos_user.id, user1.id]).execute

          expect(Rails.cache.read(isolated_key)).to eq(3)
          expect(Rails.cache.read(legacy_key)).to eq(6)
          expect(Rails.cache.read(['users', user1.id, 'todos_pending_count'])).to eq(1)
          expect(todos_user.todos_pending_count).to eq(3)
        end

        it 'writes the isolated key for User records', :aggregate_failures do
          described_class.new([todos_user, user1]).execute

          expect(Rails.cache.read(isolated_key)).to eq(3)
          expect(Rails.cache.read(legacy_key)).to eq(6)
          expect(Rails.cache.read(['users', user1.id, 'todos_pending_count'])).to eq(1)
          expect(todos_user.todos_pending_count).to eq(3)
        end

        it 'deletes the isolated key when the data_isolation feature flag is disabled', :aggregate_failures do
          Rails.cache.write(isolated_key, 10)
          stub_feature_flags(data_isolation: false)

          described_class.new([todos_user.id]).execute

          expect(Rails.cache.read(isolated_key)).to be_nil

          Rails.cache.write(isolated_key, 10)

          described_class.new([todos_user]).execute

          expect(Rails.cache.read(isolated_key)).to be_nil

          stub_feature_flags(data_isolation: true)

          expect(todos_user.todos_pending_count).to eq(3)
        end
      end

      context 'when the home Organization is not isolated' do
        include_context 'with to-dos in two organizations', isolated: false

        it 'writes only the legacy key', :aggregate_failures do
          described_class.new([todos_user.id]).execute

          expect(Rails.cache.read(legacy_key)).to eq(6)
          expect(Rails.cache.read(isolated_key)).to be_nil
        end
      end
    end
  end
end
