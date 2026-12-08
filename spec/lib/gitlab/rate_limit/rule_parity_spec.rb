# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'rate limit contract parity', feature_category: :rate_limiting do
  let(:registry) { Gitlab::ApplicationRateLimiter::LabkitAdapter::SupportedRateLimits }
  let(:document) { Labkit::RateLimit.config.rule_document }

  # Keys that stay in Ruby. collaborative_editing_bytes_by_user has a limit above
  # the schema cap of 1,000,000. EE redefines the other two under the same rule
  # name, and one name cannot carry a CE value and an EE value in the contract.
  let(:ruby_only_keys) { %i[collaborative_editing_bytes_by_user code_suggestions_api_endpoint geo_proxy] }

  def static?(rule)
    !rule.limit.respond_to?(:call) && !rule.period.respond_to?(:call)
  end

  def code_rules(key)
    [registry.rule_for(key), registry.staged_rules[key]&.log_rule].compact
  end

  # @note Matcher values compare as strings: a file rule reads every identifier value as a string.
  def comparable(rule)
    {
      name: rule.name, action: rule.action, limit: rule.limit, period: rule.period.to_i,
      characteristics: rule.characteristics, count_distinct: rule.count_distinct, ban_for: rule.ban_for,
      admit_counted_values: rule.admit_counted_values,
      match: rule.match.transform_values { |matcher| [matcher.type, matcher.value.to_s] }
    }
  end

  it 'declares every static rule in the contract and none for the other keys', :aggregate_failures do
    registry.rules.each_key do |key|
      code = code_rules(key)
      file = document.default_rules(registry.limiter_name(key))

      if static?(code.first) && !registry.cost_mode?(key) && ruby_only_keys.exclude?(key)
        expect(file.map { |rule| comparable(rule) }).to eq(code.map { |rule| comparable(rule) }),
          "#{key}: the contract entry applimiter_#{key} must carry the Ruby rule as default_rules, " \
            "or the Ruby limit must read a setting. Edit default_rules in config/rate_limits or ee/config/rate_limits."
      else
        expect(file).to be_empty,
          "#{key}: a setting-driven, cost-mode or Ruby-only key must have no default_rules in applimiter_#{key}"
      end
    end
  end

  # An entry left by a removed key would carry rules that no limiter runs.
  it 'declares default_rules only for keys the registry builds' do
    built = registry.rules.keys.map { |key| registry.limiter_name(key) }
    orphans = document.limiters.select do |name|
      name.start_with?('applimiter_') && document.default_rules(name).any?
    end - built

    expect(orphans).to be_empty, "remove these entries from config/rate_limits: #{orphans.join(', ')}"
  end

  describe 'the limit and period readers' do
    before do
      registry.reset!
    end

    after do
      registry.reset!
    end

    it 'finds the rule every limiter runs under the code rule name' do
      missing = registry.rules.keys.reject do |key|
        registry.limiter_for(key).rules.any? { |rule| rule.name == registry.rule_for(key).name }
      end

      expect(missing).to be_empty
    end

    it 'reads the rule the limiter runs, not the Ruby rule' do
      key = :auto_rollback_deployment
      contract_rule = document.default_rules(registry.limiter_name(key)).first
      changed = contract_rule.with(limit: 7)
      limiter = instance_double(Labkit::RateLimit::Limiter, rules: [changed])
      allow(registry).to receive(:limiter_for).with(key).and_return(limiter)

      expect(registry.limit_for(key)).to eq(7)
      expect(registry.period_for(key).to_i).to eq(registry.rule_for(key).period.to_i)
    end
  end

  it 'keeps every key that EE redefines in Ruby', if: Gitlab.ee? do
    ce_definitions = registry.method(:rule_definitions).super_method.call
    redefined = ce_definitions.keys.select do |key|
      ce = ce_definitions[key]
      ce = ce.rule if ce.is_a?(registry::StagedRule)
      ee = registry.rule_for(key)
      static?(ce) != static?(ee) || (static?(ce) && comparable(ce) != comparable(ee))
    end

    expect(redefined).to match_array(ruby_only_keys - [:collaborative_editing_bytes_by_user]),
      'EE redefines a different set of keys now; update ruby_only_keys and the contract entries to match'
    redefined.each do |key|
      expect(document.default_rules(registry.limiter_name(key))).to be_empty,
        "#{key} is defined in CE and EE with different values; a CE contract file would carry the EE value"
    end
  end

  describe 'a built limiter' do
    let(:static_key) { :auto_rollback_deployment }
    let(:staged_key) { :ci_config_cache_entries_per_user }
    let(:setting_key) { :ai_action }

    before do
      registry.reset!
    end

    after do
      registry.reset!
    end

    context 'with rate_limit_rules_from_file on' do
      it 'runs the bypass guard and then the file rules of a static key' do
        rules = registry.limiter_for(static_key).rules

        expect(rules.map(&:name)).to eq(["#{static_key}_bypass"] + code_rules(static_key).map(&:name))
        expect(rules.drop(1).map(&:source)).to all(eq(:file))
      end

      it 'matches rate_limit_enforced as strings on a staged key' do
        rules = registry.limiter_for(staged_key).rules.drop(1)

        expect(rules.map { |rule| rule.match[:rate_limit_enforced].value }).to eq(%w[true false])
      end

      it 'keeps the code rules of a setting-driven key' do
        expect(registry.limiter_for(setting_key).rules.drop(1).map(&:source)).to all(eq(:code))
      end

      it 'keeps the code rules when the contract was rejected at boot' do
        allow(Labkit::RateLimit.config).to receive(:rule_document)
          .and_return(Labkit::RateLimit::Config::Document.empty)

        expect(registry.limiter_for(static_key).rules.drop(1).map(&:source)).to all(eq(:code))
      end

      it 'keeps the code rules of a staged key when the contract lost one of its rules' do
        log_twin = document.default_rules(registry.limiter_name(staged_key)).last
        partial = instance_double(Labkit::RateLimit::Config::Document, default_rules: [log_twin])
        allow(Labkit::RateLimit.config).to receive(:rule_document).and_return(partial)
        allow(Gitlab::AppLogger).to receive(:error)

        rules = registry.limiter_for(staged_key).rules.drop(1)

        expect(rules.map(&:name)).to eq(code_rules(staged_key).map(&:name))
        expect(rules.map(&:source)).to all(eq(:code))
        expect(Gitlab::AppLogger).to have_received(:error).with(
          hash_including(message: 'rate_limit_contract_rules_mismatch', limiter: registry.limiter_name(staged_key))
        )
      end

      it 'reads the contract once the document is set, after a check that ran without one' do
        loaded = document
        allow(Labkit::RateLimit.config).to receive(:rule_document).and_return(nil, loaded)

        expect(registry.limiter_for(static_key).rules.drop(1).map(&:source)).to all(eq(:code))
        expect(registry.limiter_for(static_key).rules.drop(1).map(&:source)).to all(eq(:file))
      end
    end

    context 'with rate_limit_rules_from_file off' do
      before do
        stub_feature_flags(rate_limit_rules_from_file: false)
      end

      it 'runs the bypass guard and then the code rules' do
        rules = registry.limiter_for(static_key).rules

        expect(rules.map(&:name)).to eq(["#{static_key}_bypass"] + code_rules(static_key).map(&:name))
        expect(rules.drop(1).map(&:source)).to all(eq(:code))
      end
    end

    it 'follows the flag on the next check, without a rebuild' do
      stub_feature_flags(rate_limit_rules_from_file: false)
      expect(registry.limiter_for(static_key).rules.drop(1).map(&:source)).to all(eq(:code))

      stub_feature_flags(rate_limit_rules_from_file: true)
      expect(registry.limiter_for(static_key).rules.drop(1).map(&:source)).to all(eq(:file))
    end
  end
end
