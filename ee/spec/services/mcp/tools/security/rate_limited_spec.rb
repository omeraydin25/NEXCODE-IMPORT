# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Mcp::Tools::Security::RateLimited, :clean_gitlab_redis_rate_limiting, feature_category: :mcp_server do
  let_it_be(:user) { create(:user) }
  let_it_be(:other_user) { create(:user) }

  let(:supported_rate_limits) { Gitlab::ApplicationRateLimiter::LabkitAdapter::SupportedRateLimits }
  let(:limit) { 2 }
  let(:arguments) { { vulnerability_id: non_existing_record_id.to_s } }

  def call_tool(as: user)
    service = Mcp::Tools::Security::GetVulnerabilityService.new(name: 'get_vulnerability')
    service.set_cred(current_user: as)
    service.execute(request: nil, params: { arguments: arguments })
  end

  def rate_limited?(result)
    result.dig(:structuredContent, :error, :type) == Mcp::Tools::Base::Response::RATE_LIMITED_ERROR_TYPE
  end

  # Swaps in a low limit: static registry limits reject a per-call threshold override.
  # No document: labkit would add the contract rule of the same name and raise.
  before do
    rule = Labkit::RateLimit::Rule.new(
      name: 'limit_mcp_security_reads_by_user', characteristics: %i[user], limit: limit, period: 1.minute,
      action: :limit
    )
    limiter = Labkit::RateLimit::Limiter.new(
      name: 'applimiter_mcp_security_read', rules: [rule], document: nil, redis: Gitlab::Redis::RateLimiting,
      logger: Gitlab::AppLogger
    )

    allow(supported_rate_limits).to receive(:rule_for).and_call_original
    allow(supported_rate_limits).to receive(:rule_for).with(:mcp_security_read).and_return(rule)
    allow(supported_rate_limits).to receive(:limiter_for).and_call_original
    allow(supported_rate_limits).to receive(:limiter_for).with(:mcp_security_read).and_return(limiter)
  end

  describe 'security services' do
    service_classes = Dir[Rails.root.join('ee/app/services/mcp/tools/security/*_service.rb')].map do |path|
      "Mcp::Tools::Security::#{File.basename(path, '.rb').camelize}".constantize
    end

    it 'finds the security services' do
      expect(service_classes).to include(Mcp::Tools::Security::ListVulnerabilitiesService)
    end

    service_classes.each do |service_class|
      it "#{service_class.name} declares a registered rate limit", :aggregate_failures do
        expect(service_class.rate_limit_key).to be_present
        expect(supported_rate_limits.rules).to have_key(service_class.rate_limit_key)
      end
    end
  end

  describe 'registry' do
    it 'registers every rate limit a GraphQL tool declares' do
      graphql_tools = Mcp::Tools::Manager::GRAPHQL_TOOLS.merge(EE::Mcp::Tools::Manager::EE_GRAPHQL_TOOLS)
      keys = graphql_tools.values.filter_map(&:rate_limit_key).uniq

      expect(keys).to include(:mcp_security_read, :mcp_security_write)
      expect(keys).to all(satisfy { |key| supported_rate_limits.rules.key?(key) })
    end
  end

  describe 'throttling' do
    it 'throttles the call after the limit without running the query', :aggregate_failures do
      limit.times { expect(rate_limited?(call_tool)).to be(false) }

      expect(GitlabSchema).not_to receive(:execute)
      expect(rate_limited?(call_tool)).to be(true)
    end

    it 'counts calls for each user separately' do
      limit.times { call_tool }

      expect(rate_limited?(call_tool(as: other_user))).to be(false)
    end

    context 'when the user is in the throttle user allowlist' do
      before do
        allow(Gitlab::RackAttack).to receive(:user_allowlist).and_return(Set.new([user.id]))
        Gitlab::ApplicationRateLimiter.clear_memoization(:gitlab_throttle_user_allowlist)
      end

      after do
        Gitlab::ApplicationRateLimiter.clear_memoization(:gitlab_throttle_user_allowlist)
      end

      it 'does not throttle the user' do
        results = Array.new(limit + 1) { call_tool }

        expect(results).to all(satisfy { |result| !rate_limited?(result) })
      end
    end
  end

  context 'when the mcp_security_rate_limits feature flag is disabled' do
    before do
      stub_feature_flags(mcp_security_rate_limits: false)
    end

    it 'never throttles the call or checks the rate limiter', :aggregate_failures do
      allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?).and_call_original

      results = Array.new(limit + 1) { call_tool }

      expect(results).to all(satisfy { |result| !rate_limited?(result) })
      expect(Gitlab::ApplicationRateLimiter).not_to have_received(:throttled?).with(:mcp_security_read, anything)
    end
  end
end
