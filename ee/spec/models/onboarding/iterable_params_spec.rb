# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Onboarding::IterableParams, feature_category: :onboarding do
  using RSpec::Parameterized::TableSyntax

  let(:payload) { { work_email: 'john@example.com' } }

  describe '.violations' do
    subject(:violations) { described_class.violations(payload) }

    it { is_expected.to be_empty }

    it 'accepts string keys and optional params CustomersDot reads' do
      payload_with_optional = payload.merge(uid: 1, provider: 'gitlab', glm_source: 'x').stringify_keys

      expect(described_class.violations(payload_with_optional)).to be_empty
    end

    it 'reports a payload that is not a hash' do
      expect(described_class.violations(nil)).to eq(['value at root is not an object'])
    end

    where(:changes, :expected) do
      { work_email: nil }       | ['value at `/work_email` is not a string']
      { work_email: ' ' }       | ['string at `/work_email` does not match pattern: \S']
      { namespace_id: 1 }       | []
      { namespace_id: '1' }     | []
      { namespace_id: nil }     | []
      { namespace_id: 'abc' }   | ['string at `/namespace_id` does not match pattern: ^\d+$']
      { namespace_id: -1 }      | ['number at `/namespace_id` is less than: 0']
      { country: 'US' }         | []
      { create_account: false } | []
      { unknown_param: true }   | ['object property at `/unknown_param` is a disallowed additional property']
    end

    with_them do
      let(:payload) { super().merge(changes) }

      it { is_expected.to eq(expected) }
    end

    it 'reports a missing work_email' do
      expect(described_class.violations({})).to eq(['object at root is missing required properties: work_email'])
    end

    context 'when creating a CustomersDot account' do
      let(:payload) do
        super().merge(create_account: true, first_name: 'John', last_name: 'Doe', company_name: 'ACME', country: 'DE')
      end

      it { is_expected.to be_empty }

      it 'reports the params CustomersDot needs to create the account' do
        expect(described_class.violations(payload.except(:first_name, :last_name, :company_name, :country)))
          .to eq(['object at root is missing required properties: first_name, last_name, company_name, country'])
      end

      where(:changes, :expected) do
        { company_name: '' }           | ['string at `/company_name` does not match pattern: \S']
        { country: 'US' }              | ['object at root is missing required properties: state']
        { country: 'CA', state: ' ' }  | ['string at `/state` does not match pattern: \S']
        { country: 'US', state: 'CA' } | []
      end

      with_them do
        let(:payload) { super().merge(changes) }

        it { is_expected.to eq(expected) }
      end
    end
  end
end
