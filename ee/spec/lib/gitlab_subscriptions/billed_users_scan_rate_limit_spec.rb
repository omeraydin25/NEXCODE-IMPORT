# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSubscriptions::BilledUsersScanRateLimit, feature_category: :seat_cost_management do
  let_it_be(:user) { build_stubbed(:user) }
  let_it_be(:root_group) { build_stubbed(:group) }
  let_it_be(:subgroup) { build_stubbed(:group, parent: root_group) }

  describe 'RATE_LIMIT_KEYS' do
    it 'lists only staged rate limit keys', :aggregate_failures do
      supported_rate_limits = Gitlab::ApplicationRateLimiter::LabkitAdapter::SupportedRateLimits

      described_class::RATE_LIMIT_KEYS.each do |key|
        expect(supported_rate_limits.staged?(key)).to be(true)
      end
    end
  end

  describe '.rate_limit_scope' do
    it 'scopes a root namespace to the user and that namespace' do
      expect(described_class.rate_limit_scope(user, root_group)).to eq(user: user, namespace: root_group)
    end

    it 'scopes a subgroup to the user and its root namespace' do
      expect(described_class.rate_limit_scope(user, subgroup)).to eq(user: user, namespace: root_group)
    end
  end

  describe '#check_billed_users_scan_rate_limit!' do
    let(:klass) do
      Class.new do
        include GitlabSubscriptions::BilledUsersScanRateLimit

        attr_reader :current_user, :rate_limit_calls

        def initialize(current_user)
          @current_user = current_user
          @rate_limit_calls = []
        end

        def check_rate_limit!(key, scope:)
          @rate_limit_calls << { key: key, scope: scope }
        end
      end
    end

    let(:instance) { klass.new(user) }

    it 'checks every window for the current user and the root namespace' do
      instance.check_billed_users_scan_rate_limit!(subgroup)

      expect(instance.rate_limit_calls).to eq(
        described_class::RATE_LIMIT_KEYS.map { |key| { key: key, scope: { user: user, namespace: root_group } } }
      )
    end
  end
end
