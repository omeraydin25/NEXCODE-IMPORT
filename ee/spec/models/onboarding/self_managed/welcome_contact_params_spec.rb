# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Onboarding::SelfManaged::WelcomeContactParams, feature_category: :onboarding do
  using RSpec::Parameterized::TableSyntax

  let(:lead) { { email: 'jane@example.com' } }
  let(:payload) { { lead: lead } }

  describe '.violations' do
    subject(:violations) { described_class.violations(payload) }

    it { is_expected.to be_empty }

    it 'accepts string keys and the params GitLab sends' do
      lead_with_optional = lead.merge(
        first_name: 'Jane', last_name: 'Doe', company_name: 'ACME', product_interaction: 'x',
        instance_id: 'uuid', country: 'US', hostname: 'gitlab.example.com', sign_up_date: '2026-12-02'
      )

      expect(described_class.violations({ lead: lead_with_optional }.deep_stringify_keys)).to be_empty
    end

    it 'reports a payload that is not a hash' do
      expect(described_class.violations(nil)).to eq(['value at root is not an object'])
    end

    it 'reports a missing lead' do
      expect(described_class.violations({})).to eq(['object at root is missing required properties: lead'])
    end

    it 'reports a param CustomersDot does not read' do
      expect(described_class.violations(payload.merge(unknown_param: true)))
        .to eq(['object property at `/unknown_param` is a disallowed additional property'])
    end

    it 'reports a missing email' do
      expect(described_class.violations({ lead: {} }))
        .to eq(['object at `/lead` is missing required properties: email'])
    end

    context 'with lead changes' do
      # rubocop:disable Layout/LineLength -- one row per schema message
      where(:lead_changes, :expected) do
        { email: ' ' }                 | ['string at `/lead/email` does not match pattern: \S']
        { email: nil }                 | ['value at `/lead/email` is not a string']
        { sign_up_date: Date.current } | []
        { country: 1 }                 | ['value at `/lead/country` is not a string']
        { first_name: nil }            | ['value at `/lead/first_name` is not a string']
        { unknown_param: true }        | ['object property at `/lead/unknown_param` is a disallowed additional property']
      end
      # rubocop:enable Layout/LineLength

      with_them do
        let(:lead) { super().merge(lead_changes) }

        it { is_expected.to eq(expected) }
      end
    end
  end
end
