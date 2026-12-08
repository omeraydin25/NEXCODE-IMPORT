# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::RackAttack::LabkitRateLimit::Limiters, feature_category: :rate_limiting do
  before do
    described_class.reset!
  end

  after do
    described_class.reset!
  end

  describe 'classification selection', :clean_gitlab_redis_rate_limiting do
    include_context 'with labkit rate limit classification facts'

    let(:limiter) { described_class.all.fetch('rack_request_incident_management') }
    let(:alerts_notify) { { path: '/my-group/my-project/alerts/notify', method: 'POST' } }

    it 'claims an alerts/notify request while the setting is on' do
      expect(selected_in(limiter, **alerts_notify, setting_incident_management_notification: true))
        .to eq('incident_management_notification_web')
    end

    # The setting gates the only rule in this limiter, so nothing here counts the
    # request. The general web throttles still match it in their own limiter.
    it 'leaves the limiter unmatched once the setting is off' do
      expect(selected_in(limiter, **alerts_notify, setting_incident_management_notification: false)).to be_nil
    end

    # The general limiter skips verified Geo replication, so the per-project
    # companion must too, or it would 429 Geo on an overridden project.
    context 'with the per-project Git limiter' do
      let(:git_project_limiter) { described_class.all.fetch(Gitlab::RackAttack::LabkitRateLimit::ThrottleRegistry::GIT_PROJECT) }
      let(:overridden_clone) do
        {
          path: '/group/project.git/info/refs',
          setting_unauthenticated_git_http: true,
          unauthenticated_git_http_project: 'group/project'
        }
      end

      it 'skips a verified Geo request' do
        expect(selected_in(git_project_limiter, **overridden_clone, verified_geo_request: true)).to eq('skip_geo')
      end

      it 'throttles the same request when it is not from Geo' do
        expect(selected_in(git_project_limiter, **overridden_clone)).to eq('unauthenticated_git_http_project')
      end
    end
  end

  describe 'the cost budget limiter', :saas_gitlab_com_subscriptions do
    it 'ends with the system load rules, after the synthetic skips', :aggregate_failures do
      captured = {}
      allow(Labkit::RateLimit::Limiter).to receive(:new).and_wrap_original do |original, **kwargs|
        captured[kwargs[:name]] = (kwargs[:guard_rules] + kwargs[:rules]).map(&:name)
        original.call(**kwargs)
      end

      described_class.all
      names = captured.fetch(described_class::COST_BUDGET)

      expect(names.first).to eq(described_class::BYPASS_RULE_NAME)
      expect(names.last(3)).to eq(%w[system_load_per_requester_log system_load_per_runner_log system_load_per_ip_log])
    end
  end
end
