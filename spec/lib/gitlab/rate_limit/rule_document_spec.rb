# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::RateLimit::RuleDocument, feature_category: :rate_limiting do
  let(:registry) { Gitlab::ApplicationRateLimiter::LabkitAdapter::SupportedRateLimits }
  let(:rack_limiters) do
    Gitlab::RackAttack::LabkitRateLimit::ThrottleRegistry.by_limiter.keys +
      Gitlab::RackAttack::LabkitRateLimit::Limiters::COST_MODE.keys
  end

  # The initializer sets this document at boot, so these examples cover it and
  # the contract files together.
  describe 'the boot document' do
    let(:document) { Labkit::RateLimit.config.rule_document }

    # A rejected file leaves the empty document. The examples below still fail on
    # it, so this one names the cause.
    it 'holds the contract files' do
      expect(document.limiters).not_to be_empty,
        'the boot document is empty: a contract file was rejected; ' \
          'run `bundle exec rake gitlab:rate_limits:validate` for the step and detail'
    end

    # A limiter added in code fails here until its contract entry exists. A limiter
    # removed from code fails until its entry goes, or an override for it would
    # load and match nothing.
    it 'declares exactly the limiters the application builds' do
      names = registry.rules.keys.map { |key| registry.limiter_name(key) } +
        rack_limiters + [Gitlab::Auth::GitBasicAuthBan::LIMITER_NAME]

      expect(document.limiters).to match_array(names)
    end

    # The staged rules carry rate_limit_enforced in their match, so it is checked
    # with the other match keys.
    it 'lists every property the applimiter and ban rules use' do
      rules = registry.rules.transform_keys { |key| registry.limiter_name(key) }
      rules[Gitlab::Auth::GitBasicAuthBan::LIMITER_NAME] = Gitlab::Auth::GitBasicAuthBan.send(:ban_rule)

      rules.each do |name, rule|
        used = rule.characteristics + [rule.count_distinct].compact + rule.match.keys
        missing = used - document.available_properties(name)

        expect(missing).to be_empty, "#{name} uses #{missing.join(', ')}, which its contract entry does not list"
      end
    end

    # The bypass rule is a code guard rule, so a file rule must not be able to key
    # on the operational escape hatch.
    it 'leaves bypass_header out of every contract entry' do
      listed = document.limiters.select { |name| document.available_properties(name).include?(:bypass_header) }

      expect(listed).to be_empty
    end

    it 'lists every fact ClassifiedRequest exposes for the rack limiters' do
      env = Rack::MockRequest.env_for('/api/v4/projects')
      facts = Gitlab::RackAttack::LabkitRateLimit::ClassifiedRequest.new(env).labkit_facts.keys

      rack_limiters.each do |name|
        missing = facts - document.available_properties(name)

        expect(missing).to be_empty, "#{name} is missing the facts #{missing.join(', ')}"
      end
    end
  end

  describe '.load' do
    subject(:document) { described_class.load }

    it 'declares the rack limiters and the applimiter keys' do
      expect(document.limiter?('rack_request')).to be(true)
      expect(document.limiter?('applimiter_search_rate_limit')).to be(true)
    end

    context 'when a contract file is rejected' do
      let(:broken_file) { Tempfile.new(['broken', '.yaml']) }

      before do
        broken_file.write("available_limiters: [\n")
        broken_file.flush
        allow(described_class).to receive(:contract_files).and_return([broken_file.path])
      end

      after do
        broken_file.close!
      end

      it 'logs the rejection with its step and returns the empty document' do
        expect(Gitlab::AppLogger).to receive(:error)
          .with(hash_including(message: 'rate_limit_config_rejected', step: :parse))

        expect(document.limiters).to be_empty
      end

      it 'raises from the strict form' do
        expect { described_class.load!(strict: true) }
          .to raise_error(Labkit::RateLimit::Config::Error) { |error| expect(error.step).to eq(:parse) }
      end
    end
  end
end
