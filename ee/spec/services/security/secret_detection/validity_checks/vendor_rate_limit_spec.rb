# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::SecretDetection::ValidityChecks::VendorRateLimit, :clean_gitlab_redis_rate_limiting,
  :freeze_time, feature_category: :secret_detection do
  let_it_be(:user) { create(:user) }
  let_it_be(:other_user) { create(:user) }
  let_it_be(:namespace) { create(:group) }
  let_it_be(:other_namespace) { create(:group) }

  let(:vendor) { :partner_test_api }

  subject(:rate_limit) { described_class.new(user: user, namespace: namespace) }

  def charge_times(count, user: self.user, namespace: self.namespace, vendor: self.vendor)
    Array.new(count) { described_class.new(user: user, namespace: namespace).charge(vendor) }
  end

  describe '#charge' do
    it 'lets 10 calls a minute through per account, across vendors', :aggregate_failures do
      expect(charge_times(5) + charge_times(5, vendor: :partner_other_api)).to all(be_nil)
      expect(rate_limit.charge(:partner_third_api)).to eq(60)
      expect(described_class.new(user: other_user, namespace: namespace).charge(vendor)).to be_nil
    end

    it 'lets 20 calls a minute through per top-level namespace and vendor, across accounts', :aggregate_failures do
      users = create_list(:user, 2)

      expect(charge_times(10, user: users.first) + charge_times(10, user: users.last)).to all(be_nil)
      expect(charge_times(1, user: other_user)).to eq([60])
      expect(charge_times(1, user: other_user, vendor: :partner_other_api)).to eq([nil])
      expect(charge_times(1, user: other_user, namespace: other_namespace)).to eq([nil])
    end

    it 'does not spend the account budget on a call the namespace limit blocks', :aggregate_failures do
      allow(Gitlab::ApplicationRateLimiter).to receive(:peek).and_call_original
      allow(Gitlab::ApplicationRateLimiter).to receive(:peek)
        .with(described_class::BY_NAMESPACE, scope: { namespace: namespace, vendor: vendor }).and_return(true)

      expect(charge_times(10)).to all(eq(60))
      expect(rate_limit.charge(:partner_other_api)).to be_nil
    end

    it 'remembers an account block for the rest of the request, without asking Redis again', :aggregate_failures do
      charge_times(10, vendor: :partner_other_api)
      expect(rate_limit.charge(vendor)).to eq(60)

      expect(Gitlab::ApplicationRateLimiter).not_to receive(:peek)
      expect(Gitlab::ApplicationRateLimiter).not_to receive(:throttled?)
      expect(rate_limit.charge(:partner_third_api)).to eq(60)
    end

    it 'logs a block with the rule, account, top-level namespace and vendor, once per account block' do
      allow(Gitlab::AppJsonLogger).to receive(:warn)
      charge_times(10, vendor: :partner_other_api)

      2.times { rate_limit.charge(vendor) }

      expect(Gitlab::AppJsonLogger).to have_received(:warn).once.with(hash_including(
        Labkit::Fields::LOG_MESSAGE => 'Raw-token vendor call rate limited',
        Labkit::Fields::GL_USER_ID => user.id,
        Labkit::Fields::GL_ROOT_NAMESPACE_ID => namespace.id,
        'rate_limit_key' => described_class::BY_USER.to_s,
        'vendor' => vendor.to_s
      ))
    end
  end
end
