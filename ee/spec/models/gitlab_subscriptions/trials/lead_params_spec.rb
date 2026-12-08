# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSubscriptions::Trials::LeadParams, feature_category: :acquisition do
  using RSpec::Parameterized::TableSyntax

  let(:payload) do
    { first_name: 'John', last_name: 'Doe', work_email: 'john@example.com', company_name: 'ACME', country: 'DE' }
  end

  describe '.violations' do
    subject(:violations) { described_class.violations(payload) }

    it { is_expected.to be_empty }

    it 'accepts string keys and optional params CustomersDot permits' do
      payload_with_optional = payload.merge(uid: 1, provider: 'gitlab', glm_source: 'x').stringify_keys

      expect(described_class.violations(payload_with_optional)).to be_empty
    end

    it 'accepts permitted ActionController::Parameters' do
      expect(described_class.violations(ActionController::Parameters.new(payload).permit!)).to be_empty
    end

    it 'checks unpermitted ActionController::Parameters without raising' do
      expect(described_class.violations(ActionController::Parameters.new(payload.except(:country))))
        .to eq(['object at root is missing required properties: country'])
    end

    it 'reports a payload that is not a hash' do
      expect(described_class.violations(nil)).to eq(['value at root is not an object'])
    end

    it 'reports params that are not sent at all' do
      expect(described_class.violations(payload.except(:first_name, :last_name)))
        .to eq(['object at root is missing required properties: first_name, last_name'])
    end

    where(:changes, :expected) do
      { first_name: nil }               | ['value at `/first_name` is not a string']
      { last_name: ' ' }                | ['string at `/last_name` does not match pattern: \S']
      { company_name: '', country: '' } | ['string at `/company_name` does not match pattern: \S',
        'string at `/country` does not match pattern: \S']
      { country: 'US' }                 | ['object at root is missing required properties: state']
      { country: 'CA', state: ' ' }     | ['string at `/state` does not match pattern: \S']
      { country: 'US', state: 'CA' }    | []
      { first_name: 123 }               | ['value at `/first_name` is not a string']
      { country: 'US', state: {} }      | ['value at `/state` is not a string']
      { unknown_param: true }           | ['object property at `/unknown_param` is a disallowed additional property']
    end

    with_them do
      let(:payload) { super().merge(changes) }

      it { is_expected.to eq(expected) }
    end
  end
end
