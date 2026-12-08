# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSubscriptions::SelfManaged::TrialParams, feature_category: :acquisition do
  using RSpec::Parameterized::TableSyntax

  let(:trial) { { name: 'John Doe', company: 'ACME', email: 'john@example.com', country: 'DE' } }
  let(:payload) { { trial: trial } }

  describe '.violations' do
    subject(:violations) { described_class.violations(payload) }

    it { is_expected.to be_empty }

    it 'accepts string keys and the params GitLab sends' do
      trial_with_optional = trial.merge(
        language: 'en', consent_to_marketing: '1', gitlab_version: '19.7.0', instance_id: 'abc'
      )

      expect(described_class.violations({ trial: trial_with_optional }.deep_stringify_keys)).to be_empty
    end

    it 'reports a payload that is not a hash' do
      expect(described_class.violations(nil)).to eq(['value at root is not an object'])
    end

    it 'reports a missing trial' do
      expect(described_class.violations({})).to eq(['object at root is missing required properties: trial'])
    end

    it 'reports a param CustomersDot does not read' do
      expect(described_class.violations(payload.merge(unknown_param: true)))
        .to eq(['object property at `/unknown_param` is a disallowed additional property'])
    end

    it 'reports the trial params CustomersDot needs to create the trial' do
      expect(described_class.violations({ trial: {} }))
        .to eq(['object at `/trial` is missing required properties: name, company, email, country'])
    end

    context 'with trial changes' do
      # rubocop:disable Layout/LineLength -- one row per schema message
      where(:trial_changes, :expected) do
        { name: ' ' }                  | ['string at `/trial/name` does not match pattern: \S']
        { company: '' }                | ['string at `/trial/company` does not match pattern: \S']
        { email: nil }                 | ['value at `/trial/email` is not a string']
        { state: '' }                  | []
        { country: 'US' }              | ['object at `/trial` is missing required properties: state']
        { country: 'CA', state: ' ' }  | ['string at `/trial/state` does not match pattern: \S']
        { country: 'US', state: 'CA' } | []
        { unknown_param: true }        | ['object property at `/trial/unknown_param` is a disallowed additional property']
      end
      # rubocop:enable Layout/LineLength

      with_them do
        let(:trial) { super().merge(trial_changes) }

        it { is_expected.to eq(expected) }
      end
    end
  end
end
