# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSubscriptions::HandRaiseLeadParams, feature_category: :acquisition do
  using RSpec::Parameterized::TableSyntax

  let(:payload) { { work_email: 'john@example.com', country: 'DE' } }

  describe '.violations' do
    subject(:violations) { described_class.violations(payload) }

    it { is_expected.to be_empty }

    it 'accepts string keys and optional params CustomersDot reads' do
      payload_with_optional = payload.merge(uid: 1, provider: 'gitlab', glm_source: 'x').stringify_keys

      expect(described_class.violations(payload_with_optional)).to be_empty
    end

    it 'accepts permitted ActionController::Parameters' do
      expect(described_class.violations(ActionController::Parameters.new(payload).permit!)).to be_empty
    end

    it 'reports a payload that is not a hash' do
      expect(described_class.violations(nil)).to eq(['value at root is not an object'])
    end

    where(:changes, :expected) do
      { country: nil }                                  | ['value at `/country` is not a string']
      { country: ' ' }                                  | ['string at `/country` does not match pattern: \S']
      { country: nil, skip_country_validation: true }   | []
      { country: nil, skip_country_validation: false }  | ['value at `/country` is not a string']
      { country: nil, skip_country_validation: 'true' } | ['value at `/country` is not a string']
      { namespace_id: 1 }                               | []
      { namespace_id: '1' }                             | []
      { namespace_id: nil }                             | []
      { namespace_id: 'abc' }                           | ['string at `/namespace_id` does not match pattern: ^\d+$']
      { namespace_id: -1 }                              | ['number at `/namespace_id` is less than: 0']
    end

    with_them do
      let(:payload) { super().merge(changes) }

      it { is_expected.to eq(expected) }
    end

    it 'reports a param CustomersDot does not read' do
      expect(described_class.violations(payload.merge(unknown_param: true)))
        .to eq(['object property at `/unknown_param` is a disallowed additional property'])
    end

    it 'reports a missing country unless country validation is skipped', :aggregate_failures do
      expect(described_class.violations({})).to eq(['object at root is missing required properties: country'])
      expect(described_class.violations({ skip_country_validation: true })).to be_empty
    end
  end
end
