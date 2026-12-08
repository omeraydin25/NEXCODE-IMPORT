# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::RateLimit::CostRules, feature_category: :rate_limiting do
  let(:limiters) { Gitlab::RackAttack::LabkitRateLimit::Limiters }
  let(:registry) { Gitlab::RackAttack::LabkitRateLimit::ThrottleRegistry }
  let(:system_load_rules) { %w[system_load_per_requester_log system_load_per_runner_log system_load_per_ip_log] }

  describe '.for_limiter' do
    context 'on GitLab.com', :saas_gitlab_com_subscriptions do
      it 'supplies the system load rules to the cost budget only', :aggregate_failures do
        expect(described_class.for_limiter(limiters::COST_BUDGET).map(&:name)).to eq(system_load_rules)
        expect(described_class.for_limiter(registry::GENERAL)).to be_empty
        expect(described_class.for_limiter(registry::PROTECTED)).to be_empty
      end

      it 'builds :log rules at 2,000 request-seconds a minute' do
        expect(described_class.for_limiter(limiters::COST_BUDGET))
          .to all(have_attributes(action: :log, limit: 2000, period: 60))
      end
    end

    it 'supplies no rule off GitLab.com' do
      stub_saas_features(gitlab_com_subscriptions: false)

      expect(described_class.for_limiter(limiters::COST_BUDGET)).to be_empty
    end
  end

  describe 'charging the cost budget', :saas_gitlab_com_subscriptions, :clean_gitlab_redis_rate_limiting do
    let(:limiter) { limiters.all.fetch(limiters::COST_BUDGET) }

    let(:facts) do
      { ip: '1.2.3.4', requester_id: '42', requester_type: 'user', runner_id: nil, path: '/api/v4/projects',
        method: 'GET', system_load_active: true }
    end

    before do
      limiters.reset!
    end

    after do
      limiters.reset!
    end

    it 'charges a requester the cost of the request' do
      result = limiter.check(facts, cost: 1.5)

      expect(result).to have_attributes(
        rule: have_attributes(name: 'system_load_per_requester_log'), info: have_attributes(count: 1.5)
      )
    end

    it 'charges a runner by runner, and an anonymous request by IP', :aggregate_failures do
      runner = limiter.check(facts.merge(requester_id: nil, requester_type: nil, runner_id: '7'), cost: 1.5)
      anonymous = limiter.check(facts.merge(requester_id: nil, requester_type: nil), cost: 1.5)

      expect(runner.rule.name).to eq('system_load_per_runner_log')
      expect(anonymous.rule.name).to eq('system_load_per_ip_log')
    end

    it 'charges each request to exactly one client rule' do
      result = limiter.check(facts, cost: 1.5)

      expect(result.evaluations.size).to eq(1)
    end

    it 'reports a client over budget as exceeded but never blocks', :aggregate_failures do
      limiter.check(facts, cost: 2000)
      result = limiter.check(facts, cost: 1.5)

      expect(result).to have_attributes(exceeded?: true, action: :allow)
      expect(limiter.peek(facts)).to have_attributes(exceeded?: true, action: :allow)
    end

    it 'charges nothing while the flag fact is off' do
      result = limiter.check(facts.merge(system_load_active: false), cost: 1.5)

      expect(result.matched?).to be(false)
    end

    it 'skips the bypass header' do
      result = limiter.check(facts.merge(bypass: true), cost: 1.5)

      expect(result).to have_attributes(skipped?: true, evaluations: [])
    end

    it 'still charges job-token traffic on the runner-jobs path to the job user' do
      result = limiter.check(facts.merge(runner_jobs: true, path: '/api/v4/jobs/request'), cost: 1.5)

      expect(result.rule.name).to eq('system_load_per_requester_log')
    end
  end
end
