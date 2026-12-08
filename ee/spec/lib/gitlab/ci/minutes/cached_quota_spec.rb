# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Ci::Minutes::CachedQuota, feature_category: :hosted_runners do
  let_it_be(:namespace) { create(:namespace, shared_runners_minutes_limit: 100) }

  let(:cached_quota) { described_class.new(namespace) }

  describe '#track_consumption', :redis do
    subject { cached_quota.track_consumption(consumption) }

    let(:consumption) { 10 }

    context 'when the cache is cold' do
      it 'stores the remaining minutes in the cache and decrements them from there', :freeze_time do
        expect(cached_quota).to receive(:uncached_current_balance).and_call_original

        expect(subject).to eq(90.0)

        ::Gitlab::Redis::SharedState.with do |redis|
          expect(redis.ttl(cached_quota.cache_key)).to eq(described_class::TTL_REMAINING_MINUTES)
        end
      end
    end

    context 'when the cache is warm' do
      before do
        ::Gitlab::Redis::SharedState.with do |redis|
          redis.set(cached_quota.cache_key, 80.0, ex: 20)
        end
      end

      it 'only decrements the consumption', :freeze_time do
        expect(cached_quota).not_to receive(:uncached_current_balance)

        expect(subject).to eq(70.0)

        ::Gitlab::Redis::SharedState.with do |redis|
          expect(redis.ttl(cached_quota.cache_key)).to eq(described_class::TTL_REMAINING_MINUTES)
        end
      end
    end
  end

  describe '#expire!' do
    subject { cached_quota.expire! }

    before do
      ::Gitlab::Redis::SharedState.with do |redis|
        redis.set(cached_quota.cache_key, 80.0, ex: 20)
      end
    end

    it 'expires the key' do
      subject

      ::Gitlab::Redis::SharedState.with do |redis|
        expect(redis.exists?(cached_quota.cache_key)).to be(false)
      end
    end
  end

  describe '#cache_key', :freeze_time do
    let(:now) { Time.current.utc }

    it 'is scoped to the namespace and the current month' do
      expect(cached_quota.cache_key).to eq("ci:minutes:namespaces:#{namespace.id}:#{now.year}#{now.month}:remaining")
    end
  end

  context 'when the group is in the default Organization', :freeze_time do
    # rubocop:disable Gitlab/RSpec/AvoidCreateDefaultOrganization -- exercising the default Organization short-circuit
    let_it_be(:default_organization) { create(:organization, :default) }
    # rubocop:enable Gitlab/RSpec/AvoidCreateDefaultOrganization
    let_it_be(:group) { create(:group, organization: default_organization) }

    it 'is scoped to the group without looking up a nominated group' do
      expect(Rails.cache).not_to receive(:fetch)

      now = Time.current.utc
      expect(described_class.new(group).cache_key)
        .to eq("ci:minutes:namespaces:#{group.id}:#{now.year}#{now.month}:remaining")
    end
  end

  context 'when the namespace is in a billed Organization', :saas do
    let_it_be(:organization) { create(:organization) }
    let_it_be_with_refind(:nominated_group) do
      create(:group, organization: organization, shared_runners_minutes_limit: 2_000)
    end

    let_it_be_with_refind(:other_group) { create(:group, organization: organization) }
    let_it_be_with_refind(:organization_gitlab_subscription) do
      create(:organization_gitlab_subscription, organization: organization,
        gitlab_subscription: create(:gitlab_subscription, namespace: nominated_group))
    end

    describe '#cache_key', :freeze_time do
      let(:now) { Time.current.utc }

      context 'when organization_billing is enabled for the Organization' do
        before do
          stub_feature_flags(organization_billing: organization)
        end

        it 'shares one key across the top-level groups of the Organization' do
          expected_key =
            "ci:minutes:organizations:#{organization.id}:namespaces:#{nominated_group.id}:" \
              "#{now.year}#{now.month}:remaining"

          expect(described_class.new(nominated_group).cache_key).to eq(expected_key)
          expect(described_class.new(other_group).cache_key).to eq(expected_key)
        end

        it 'changes the key when the Organization nominates a different group' do
          key_before = described_class.new(Group.find(other_group.id)).cache_key

          organization_gitlab_subscription.update!(
            gitlab_subscription: create(:gitlab_subscription, namespace: other_group)
          )

          key_after = described_class.new(Group.find(other_group.id)).cache_key

          expect(key_after).to include("namespaces:#{other_group.id}:")
          expect(key_after).not_to eq(key_before)
        end
      end

      context 'when the nominated group is cached', :use_clean_rails_memory_store_caching do
        before do
          stub_feature_flags(organization_billing: organization)
        end

        it 'builds the key without loading the Organization again' do
          expected_key = described_class.new(Group.find(nominated_group.id)).cache_key
          group = Group.find(other_group.id)

          recorder = ActiveRecord::QueryRecorder.new { expect(described_class.new(group).cache_key).to eq(expected_key) }

          expect(recorder.count).to eq(0)
        end

        it 'switches keys at once when the flag changes, even with a warm cache' do
          stub_feature_flags(organization_billing: false)
          per_group_key = described_class.new(Group.find(other_group.id)).cache_key

          stub_feature_flags(organization_billing: organization)
          shared_key = described_class.new(Group.find(other_group.id)).cache_key

          expect(shared_key).to eq(described_class.new(Group.find(nominated_group.id)).cache_key)
          expect(shared_key).not_to eq(per_group_key)

          stub_feature_flags(organization_billing: false)

          expect(described_class.new(Group.find(other_group.id)).cache_key).to eq(per_group_key)
        end
      end

      context 'when organization_billing is disabled' do
        before do
          stub_feature_flags(organization_billing: false)
        end

        it 'is scoped to the namespace itself' do
          expect(described_class.new(other_group).cache_key)
            .to eq("ci:minutes:namespaces:#{other_group.id}:#{now.year}#{now.month}:remaining")
        end
      end
    end

    describe '#track_consumption', :redis do
      before_all do
        create(:ci_namespace_monthly_usage, namespace: nominated_group, amount_used: 600)
        create(:ci_namespace_monthly_usage, namespace: other_group, amount_used: 500)
      end

      before do
        stub_feature_flags(organization_billing: organization)
      end

      it 'tracks consumption of every top-level group against one shared balance' do
        expect(described_class.new(nominated_group).track_consumption(10)).to eq(890.0)
        expect(described_class.new(other_group).track_consumption(5)).to eq(885.0)
      end
    end
  end
end
