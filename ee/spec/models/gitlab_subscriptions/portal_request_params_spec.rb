# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSubscriptions::PortalRequestParams, feature_category: :acquisition do
  let(:params_class) { GitlabSubscriptions::Trials::LeadParams }
  let(:payload) do
    { first_name: 'John', last_name: 'Doe', work_email: 'john@example.com', company_name: 'ACME', country: 'DE' }
  end

  describe '.contract' do
    it 'raises when the class already has a contract' do
      expect { Class.new(params_class) { contract :other } }
        .to raise_error(ArgumentError, /already has the trial_lead contract/)
    end
  end

  describe '.violations' do
    it 'raises for a class without a contract, so no payload passes unchecked' do
      expect { described_class.violations(payload) }.to raise_error(ArgumentError, /has no contract/)
    end
  end

  describe '.report_violations' do
    subject(:report_violations) { params_class.report_violations(payload) }

    it 'does not report a payload that matches the contract' do
      expect(Gitlab::ErrorTracking).not_to receive(:track_and_raise_for_dev_exception)

      report_violations
    end

    context 'when the payload breaks the contract' do
      let(:payload) { super().except(:company_name).merge(unknown_param: true) }
      let(:message) do
        'Params do not match the CustomersDot trial_lead request contract: ' \
          'object at root is missing required properties: company_name; ' \
          'object property at `/unknown_param` is a disallowed additional property'
      end

      it 'raises in development and test' do
        expect { report_violations }.to raise_error(described_class::ViolationError, message)
      end

      it 'only reports the violations in production' do
        allow(Gitlab::ErrorTracking).to receive(:should_raise_for_dev?).and_return(false)
        expect(Gitlab::ErrorTracking).to receive(:track_and_raise_for_dev_exception)
          .with(an_instance_of(described_class::ViolationError).and(having_attributes(message: message)),
            contract: :trial_lead).and_call_original

        expect { report_violations }.not_to raise_error
      end
    end
  end
end
