# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'rate limit plan rules contract parity', :saas_gitlab_com_subscriptions,
  :clean_gitlab_redis_rate_limiting, feature_category: :rate_limiting do
  let(:limiters) { Gitlab::RackAttack::LabkitRateLimit::Limiters }
  let(:general) { Gitlab::RackAttack::LabkitRateLimit::ThrottleRegistry::GENERAL }
  let(:document) { Labkit::RateLimit.config.rule_document }
  let(:code_rules) { Gitlab::RateLimit::PlanRules::RULES }

  # @note The match is not compared: the file rules read the Task 7.2 path-class facts where the code rules
  #   read regex lists, so the identifier table below compares behaviour instead.
  def comparable(rule)
    {
      name: rule.name, action: rule.action, limit: rule.limit, period: rule.period.to_i,
      characteristics: rule.characteristics
    }
  end

  before do
    limiters.reset!
  end

  after do
    limiters.reset!
  end

  it 'declares every plan rule as a protected default rule of rack_request in code order', :aggregate_failures do
    file_rules = document.default_rules(general)

    expect(file_rules.map { |rule| comparable(rule) }).to eq(code_rules.map { |rule| comparable(rule) })
    expect(document.protected_rules(general)).to match_array(code_rules.map(&:name))
  end

  describe 'the general limiter' do
    # @note The facts ClassifiedRequest sets for a GitLab.com request with every plan flag on. The path-class
    #   facts come from the same regexes the classifier uses, so a row cannot contradict its own path.
    def facts_for(path, overrides)
      path_class = EE::Gitlab::RackAttack::LabkitRateLimit::ClassifiedRequest.path_class_regexes
        .transform_values { |regex| regex.match?(path) }

      {
        path: path, method: 'GET', ip: '203.0.113.7', requester_id: '42', requester_type: 'user', runner_id: nil,
        requester_plan: 'free', target_namespace_plan: nil, expired_oauth_token_id: nil, web_or_frontend: false,
        unauthenticated_limits_active: true, unauthenticated_enforced: true, expired_oauth_token_enforced: false,
        anonymous_graphql_limits_active: false, anonymous_graphql_enforced: false, packages_api: false,
        plan_limits_free_info: true, plan_limits_free_enforce: true,
        plan_limits_premium_info: true, plan_limits_premium_enforce: true,
        plan_limits_ultimate_info: true, plan_limits_ultimate_enforce: true,
        mcp_sustained_limits_free_info: true, mcp_sustained_limits_free_enforce: true,
        mcp_sustained_limits_premium_info: true, mcp_sustained_limits_premium_enforce: true,
        mcp_sustained_limits_ultimate_info: true, mcp_sustained_limits_ultimate_enforce: true,
        **path_class
      }.merge(overrides)
    end

    def peek(flag_on, facts)
      stub_feature_flags(rate_limit_rules_from_file: flag_on)
      limiters.all.fetch(general).peek(facts)
    end

    anonymous = { requester_id: nil, requester_type: nil, requester_plan: nil }

    where(:row, :path, :overrides) do
      [
        ['free api', '/api/v4/projects', {}],
        ['free web', '/group/project/-/issues', { web_or_frontend: true }],
        ['free git http', '/group/project.git/info/refs', {}],
        ['free git continuation', '/group/project.git/git-upload-pack', {}],
        ['free lfs', "/group/project.git/gitlab-lfs/objects/#{'a' * 64}", {}],
        ['free dependency proxy', '/v2/group/dependency_proxy/containers/alpine/manifests/latest', {}],
        ['free upload', '/group/project/uploads/0123456789abcdef0123456789abcdef/image.png', {}],
        ['free telemetry', '/api/v4/usage_data/track_event', {}],
        ['premium api', '/api/v4/projects', { requester_plan: 'premium' }],
        ['ultimate api', '/api/v4/projects', { requester_plan: 'ultimate' }],
        ['free mcp', '/api/v4/mcp', {}],
        ['premium mcp', '/api/v4/mcp/tools', { requester_plan: 'premium' }],
        ['ultimate mcp', '/api/v4/mcp', { requester_plan: 'ultimate' }],
        ['free packages', '/api/v4/projects/1/packages/npm/foo', { packages_api: true }],
        ['premium packages', '/api/v4/projects/1/packages/npm/foo', { requester_plan: 'premium', packages_api: true }],
        ['ultimate packages', '/api/v4/projects/1/packages/npm/foo',
          { requester_plan: 'ultimate', packages_api: true }],
        ['anonymous packages', '/api/v4/projects/1/packages/npm/foo', anonymous.merge(packages_api: true)],
        ['anonymous no namespace', '/api/v4/projects', anonymous],
        ['anonymous free namespace', '/group/project', anonymous.merge(target_namespace_plan: 'free')],
        ['anonymous paid namespace', '/group/project', anonymous.merge(target_namespace_plan: 'ultimate')],
        ['anonymous sign-in', '/users/sign_in', anonymous],
        ['anonymous graphql', '/api/graphql',
          anonymous.merge(anonymous_graphql_limits_active: true, anonymous_graphql_enforced: true)],
        ['anonymous slack app', '/api/v4/slack/trigger', anonymous],
        ['expired token', '/api/v4/user',
          anonymous.merge(expired_oauth_token_id: 'tok1', expired_oauth_token_enforced: true)],
        ['expired token on sign-in', '/users/sign_in',
          anonymous.merge(expired_oauth_token_id: 'tok1', expired_oauth_token_enforced: true)],
        ['runner', '/api/v4/jobs/request', anonymous.merge(runner_id: '9')]
      ]
    end

    def expect_same_outcome(facts)
      from_code = peek(false, facts)
      from_file = peek(true, facts)

      expect(from_file.evaluations.map { |e| e.rule.name }).to eq(from_code.evaluations.map { |e| e.rule.name })
      expect(from_file.rule&.name).to eq(from_code.rule&.name)
      expect(from_file.skipped?).to eq(from_code.skipped?)
    end

    with_them do
      it 'matches the same plan rules in the same order from the contract as from code', :aggregate_failures do
        expect_same_outcome(facts_for(path, overrides))
      end

      it 'matches the same log rules when no flag enforces', :aggregate_failures do
        facts = facts_for(path, overrides).to_h do |fact, value|
          [fact, fact.end_with?('_enforce', '_enforced') ? false : value]
        end

        expect_same_outcome(facts)
      end
    end

    it 'runs the synthetic skips as guards, then the file plan rules, then the code rules with their claims',
      :aggregate_failures do
      stub_feature_flags(rate_limit_rules_from_file: true)
      rules = limiters.all.fetch(general).rules
      names = rules.map(&:name)
      plan_start = names.index(code_rules.first.name)

      expect(names.first).to eq(Gitlab::RackAttack::LabkitRateLimit::Limiters::BYPASS_RULE_NAME)
      expect(plan_start).not_to be_nil
      expect(names[plan_start, code_rules.size]).to eq(code_rules.map(&:name))
      expect(rules[plan_start, code_rules.size].map(&:source)).to all(eq(:file))
      # A registry rule's claim ends evaluation, so the plan rules must come before every registry rule.
      expect(names[plan_start + code_rules.size])
        .to eq(Gitlab::RackAttack::LabkitRateLimit::ThrottleRegistry.by_limiter.fetch(general).first.rule_name)
      expect(names.index('authenticated_api_claim')).to eq(names.index('authenticated_api') + 1)
    end

    it 'follows the flag on the next request, without a rebuild' do
      stub_feature_flags(rate_limit_rules_from_file: false)
      expect(limiters.all.fetch(general).rules.map(&:source)).to all(eq(:code))

      stub_feature_flags(rate_limit_rules_from_file: true)
      expect(limiters.all.fetch(general).rules.map(&:source)).to include(:file)
    end

    it 'keeps the code plan rules when the contract lost one of them', :aggregate_failures do
      partial = instance_double(Labkit::RateLimit::Config::Document,
        default_rules: document.default_rules(general).drop(1))
      allow(Labkit::RateLimit.config).to receive(:rule_document).and_return(partial)
      allow(Gitlab::AppLogger).to receive(:error)
      stub_feature_flags(rate_limit_rules_from_file: true)

      rules = limiters.all.fetch(general).rules

      expect(rules.map(&:source)).to all(eq(:code))
      expect(rules.map(&:name)).to include(code_rules.first.name)
      expect(Gitlab::AppLogger).to have_received(:error)
        .with(hash_including(message: 'rate_limit_contract_rules_mismatch', limiter: general))
    end

    it 'reads the contract once the document is set, after a request that ran without one' do
      loaded = document
      allow(Labkit::RateLimit.config).to receive(:rule_document).and_return(nil, loaded)
      stub_feature_flags(rate_limit_rules_from_file: true)

      expect(limiters.all.fetch(general).rules.map(&:source)).to all(eq(:code))
      expect(limiters.all.fetch(general).rules.map(&:source)).to include(:file)
    end

    it 'builds every limiter with the document when the flag is on' do
      stub_feature_flags(rate_limit_rules_from_file: true)
      documents = {}
      allow(Labkit::RateLimit::Limiter).to receive(:new).and_wrap_original do |original, **args|
        documents[args[:name]] = args[:document]
        original.call(**args)
      end

      expect(limiters.all.keys.size).to be > 1
      expect(documents.slice(*limiters.all.keys).values).to all(be(document))
    end

    it 'builds every limiter without a document when the flag is off' do
      stub_feature_flags(rate_limit_rules_from_file: false)
      documents = {}
      allow(Labkit::RateLimit::Limiter).to receive(:new).and_wrap_original do |original, **args|
        documents[args[:name]] = args[:document]
        original.call(**args)
      end

      expect(documents.slice(*limiters.all.keys).values).to all(be_nil)
    end

    context 'when not on GitLab.com' do
      before do
        allow(Gitlab::RateLimit::PlanRules).to receive(:for_limiter).and_return([])
        allow(Gitlab::AppLogger).to receive(:error)
        stub_feature_flags(rate_limit_rules_from_file: true)
      end

      it 'keeps the limiter free of plan rules with the flag on', :aggregate_failures do
        rules = limiters.all.fetch(general).rules

        expect(rules.map(&:source)).to all(eq(:code))
        expect(rules.map(&:name)).not_to include(code_rules.first.name)
        expect(Gitlab::AppLogger).not_to have_received(:error)
      end

      it 'still builds the other limiters with the document' do
        documents = {}
        allow(Labkit::RateLimit::Limiter).to receive(:new).and_wrap_original do |original, **args|
          documents[args[:name]] = args[:document]
          original.call(**args)
        end
        names = limiters.all.keys - [general]

        expect(documents[general]).to be_nil
        expect(documents.slice(*names).values).to all(be(document))
      end
    end
  end
end
