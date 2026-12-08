# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Todos::PendingCountCache, :use_clean_rails_memory_store_caching, feature_category: :notifications do
  let_it_be(:isolated_organization) { create(:organization, :isolated) }
  let_it_be(:organization) { create(:organization) }
  let_it_be(:isolated_user) { create(:user, organization: isolated_organization) }
  let_it_be(:user) { create(:user, organization: organization) }

  describe '.key' do
    it 'keeps the legacy key without an Organization' do
      expect(described_class.key(1)).to eq(['users', 1, 'todos_pending_count'])
    end

    it 'appends the Organization ID' do
      expect(described_class.key(1, 2)).to eq(['users', 1, 'todos_pending_count', 2])
    end
  end

  describe '.read_key' do
    it 'returns the Organization key and ID for a user in an isolated Organization' do
      expect(described_class.read_key(isolated_user))
        .to eq([described_class.key(isolated_user.id, isolated_organization.id), isolated_organization.id])
    end

    it 'returns the legacy key for a user in an Organization that is not isolated' do
      expect(described_class.read_key(user)).to eq([described_class.key(user.id), nil])
    end

    it 'returns the legacy key when the data_isolation feature flag is disabled' do
      stub_feature_flags(data_isolation: false)

      expect(described_class.read_key(isolated_user)).to eq([described_class.key(isolated_user.id), nil])
    end

    it 'returns the legacy key without a query for a user without an Organization' do
      user_without_organization = build_stubbed(:user, organization_id: nil)
      result = nil

      expect { result = described_class.read_key(user_without_organization) }.not_to exceed_query_limit(0)
      expect(result).to eq([described_class.key(user_without_organization.id), nil])
    end

    it 'looks up the isolation once per request', :request_store, :aggregate_failures do
      expect { described_class.read_key(isolated_user) }.to match_query_count(1)
      expect { described_class.read_key(isolated_user) }.not_to exceed_query_limit(0)
    end

    context 'with an isolated current Organization' do
      include_context 'with an isolated current organization'

      let_it_be(:current_organization_user) { create(:user, organization: current_organization) }

      before do
        stub_feature_flags(data_isolation: true)
      end

      it 'uses the current Organization without a query', :aggregate_failures do
        result = nil

        expect { result = described_class.read_key(current_organization_user) }.not_to exceed_query_limit(0)
        expect(result).to eq([described_class.key(current_organization_user.id, current_organization.id),
          current_organization.id])
      end
    end
  end

  describe '.delete' do
    let(:legacy_key) { described_class.key(isolated_user.id) }
    let(:isolated_key) { described_class.key(isolated_user.id, isolated_organization.id) }

    before do
      Rails.cache.write(legacy_key, 6)
      Rails.cache.write(isolated_key, 3)
    end

    it 'deletes the legacy and Organization keys', :aggregate_failures do
      described_class.delete(isolated_user.id, isolated_organization.id)

      expect(Rails.cache.read(legacy_key)).to be_nil
      expect(Rails.cache.read(isolated_key)).to be_nil
    end

    it 'deletes both keys when the data_isolation feature flag is disabled', :aggregate_failures do
      stub_feature_flags(data_isolation: false)

      described_class.delete(isolated_user.id, isolated_organization.id)

      expect(Rails.cache.read(legacy_key)).to be_nil
      expect(Rails.cache.read(isolated_key)).to be_nil
    end
  end

  describe '.delete_for' do
    let(:cache_keys) do
      [
        described_class.key(isolated_user.id),
        described_class.key(isolated_user.id, isolated_organization.id),
        described_class.key(user.id),
        described_class.key(user.id, organization.id)
      ]
    end

    before do
      cache_keys.each { |cache_key| Rails.cache.write(cache_key, 1) }
    end

    it 'deletes both keys of each user regardless of the data_isolation feature flag' do
      stub_feature_flags(data_isolation: false)

      described_class.delete_for([[isolated_user.id, isolated_organization.id], [user.id, organization.id]])

      expect(cache_keys.map { |cache_key| Rails.cache.read(cache_key) }).to all(be_nil)
    end

    it 'deletes the keys in slices of DELETE_BATCH_SIZE', :aggregate_failures do
      stub_const("#{described_class}::DELETE_BATCH_SIZE", 3)

      expect(Rails.cache).to receive(:delete_multi).twice.and_call_original

      described_class.delete_for([[isolated_user.id, isolated_organization.id], [user.id, organization.id]])

      expect(cache_keys.map { |cache_key| Rails.cache.read(cache_key) }).to all(be_nil)
    end

    it 'does nothing without users' do
      expect(Rails.cache).not_to receive(:delete_multi)

      described_class.delete_for([])
    end
  end

  describe '.delete_for_user_ids' do
    let(:legacy_key) { described_class.key(isolated_user.id) }
    let(:isolated_key) { described_class.key(isolated_user.id, isolated_organization.id) }

    before do
      Rails.cache.write(legacy_key, 6)
      Rails.cache.write(isolated_key, 3)
    end

    it 'deletes both keys of each user regardless of the data_isolation feature flag', :aggregate_failures do
      stub_feature_flags(data_isolation: false)

      described_class.delete_for_user_ids([isolated_user.id])

      expect(Rails.cache.read(legacy_key)).to be_nil
      expect(Rails.cache.read(isolated_key)).to be_nil
    end

    it 'deletes the legacy key of users the users lookup misses' do
      allow(described_class).to receive(:organization_ids_by_user_id).and_return({})

      expect { described_class.delete_for_user_ids([isolated_user.id]) }
        .to change { Rails.cache.read(legacy_key) }.from(6).to(nil)
    end
  end

  describe '.organization_ids_by_user_id' do
    it 'returns the home Organization ID of each user regardless of the data_isolation feature flag' do
      stub_feature_flags(data_isolation: false)

      expect(described_class.organization_ids_by_user_id([isolated_user.id, user.id]))
        .to eq({ isolated_user.id => isolated_organization.id, user.id => organization.id })
    end
  end

  describe '.delete_organization_keys_for' do
    let(:legacy_keys) { [described_class.key(isolated_user.id), described_class.key(user.id)] }
    let(:organization_keys) do
      [described_class.key(isolated_user.id, isolated_organization.id), described_class.key(user.id, organization.id)]
    end

    let(:pairs) { [[isolated_user.id, isolated_organization.id], [user.id, organization.id]] }

    before do
      (legacy_keys + organization_keys).each { |cache_key| Rails.cache.write(cache_key, 1) }
    end

    it 'deletes only the Organization keys', :aggregate_failures do
      described_class.delete_organization_keys_for(pairs)

      expect(organization_keys.map { |cache_key| Rails.cache.read(cache_key) }).to all(be_nil)
      expect(legacy_keys.map { |cache_key| Rails.cache.read(cache_key) }).to all(eq(1))
    end

    it 'leaves the keys of a user without an Organization untouched', :aggregate_failures do
      described_class.delete_organization_keys_for([[isolated_user.id, isolated_organization.id], [user.id, nil]])

      expect(Rails.cache.read(described_class.key(isolated_user.id, isolated_organization.id))).to be_nil
      expect([described_class.key(user.id), described_class.key(user.id, organization.id)]
        .map { |cache_key| Rails.cache.read(cache_key) }).to all(eq(1))
    end

    it 'deletes the keys in slices of DELETE_BATCH_SIZE' do
      stub_const("#{described_class}::DELETE_BATCH_SIZE", 1)

      expect(Rails.cache).to receive(:delete_multi).twice.and_call_original

      described_class.delete_organization_keys_for(pairs)
    end

    it 'does nothing without users' do
      expect(Rails.cache).not_to receive(:delete_multi)

      described_class.delete_organization_keys_for({})
    end
  end

  describe '.isolated_organization_ids_by_user_id' do
    let(:organization_ids) { { isolated_user.id => isolated_organization.id, user.id => organization.id } }

    it 'returns the users whose count is isolated' do
      expect(described_class.isolated_organization_ids_by_user_id(organization_ids))
        .to eq({ isolated_user.id => isolated_organization.id })
    end

    it 'returns an empty hash when the data_isolation feature flag is disabled' do
      stub_feature_flags(data_isolation: false)

      expect(described_class.isolated_organization_ids_by_user_id(organization_ids)).to eq({})
    end

    it 'looks up all Organizations in one query and caches them for the request', :request_store,
      :aggregate_failures do
      other_isolated_user = create(:user, organization: create(:organization, :isolated))
      organization_ids[other_isolated_user.id] = other_isolated_user.organization_id
      result = nil

      expect { result = described_class.isolated_organization_ids_by_user_id(organization_ids) }
        .to match_query_count(1)
      expect(result).to eq(organization_ids.except(user.id))
      expect { described_class.read_key(isolated_user) }.not_to exceed_query_limit(0)
      expect { described_class.read_key(user) }.not_to exceed_query_limit(0)
    end
  end
end
