# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::RateLimit::RuleDocument, feature_category: :rate_limiting do
  let(:rack_limiters) do
    Gitlab::RackAttack::LabkitRateLimit::ThrottleRegistry.by_limiter.keys +
      Gitlab::RackAttack::LabkitRateLimit::Limiters::COST_MODE.keys
  end

  describe '.contract_files' do
    it 'adds the EE contract files after the CE ones' do
      files = described_class.contract_files
      ee_dir = Rails.root.join('ee/config/rate_limits').to_s

      expect(files).to include(Rails.root.join('ee/config/rate_limits/rack_request_plans.yaml').to_s)
      expect(files.drop_while { |file| !file.start_with?(ee_dir) }).to all(start_with(ee_dir))
    end
  end

  describe '.load' do
    subject(:document) { described_class.load }

    it 'declares the EE limiter' do
      expect(document.limiter?('rack_request_incident_management')).to be(true)
    end

    it 'adds the EE facts to the CE rack limiters' do
      expect(document.available_properties('rack_request')).to include(
        :requester_plan, :target_namespace_plan, :plan_limits_free_info, :mcp_sustained_limits_ultimate_enforce
      )
    end
  end

  describe 'the boot document' do
    let(:document) { Labkit::RateLimit.config.rule_document }

    # The plan facts exist on GitLab.com only and the MCP plan flags on an MCP path
    # only, so one request does not show every fact. The match is exact: a property
    # no fact backs would let a rule validate and never match.
    it 'lists exactly the facts ClassifiedRequest exposes for the rack limiters', :saas_gitlab_com_subscriptions do
      facts = %w[/api/v4/projects /api/v4/mcp].flat_map do |path|
        env = Rack::MockRequest.env_for(path)
        Gitlab::RackAttack::LabkitRateLimit::ClassifiedRequest.new(env).labkit_facts.keys
      end.uniq

      rack_limiters.each do |name|
        expect(document.available_properties(name)).to match_array(facts), name
      end
    end
  end
end
