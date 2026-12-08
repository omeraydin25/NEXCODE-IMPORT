# frozen_string_literal: true

RSpec.shared_examples 'a rate-limited MCP GraphQL service' do |key|
  it "declares the #{key} rate limit" do
    expect(service.class.rate_limit_key).to eq(key)
  end

  context 'when the user is throttled' do
    before do
      allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?).and_call_original
      allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?)
        .with(key, scope: { user: user }).and_return(true)
    end

    it 'returns a rate_limited error without running the GraphQL query', :aggregate_failures do
      expect(GitlabSchema).not_to receive(:execute)

      result = service.execute(request: nil, params: { arguments: arguments })

      expect(result[:isError]).to be(true)
      expect(result.dig(:structuredContent, :error)).to include(
        type: 'rate_limited',
        limit: key.to_s,
        retry_after_seconds: Gitlab::ApplicationRateLimiter.period_for(key).to_i
      )
    end

    context 'when the mcp_security_rate_limits feature flag is disabled' do
      before do
        stub_feature_flags(mcp_security_rate_limits: false)
      end

      it 'does not check or apply the rate limit', :aggregate_failures do
        result = service.execute(request: nil, params: { arguments: arguments })

        expect(result.dig(:structuredContent, :error, :type)).not_to eq('rate_limited')
        expect(Gitlab::ApplicationRateLimiter).not_to have_received(:throttled?).with(key, anything)
      end
    end
  end
end
