# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSubscriptions::CreateLeadService, feature_category: :acquisition do
  let_it_be(:user) { create(:user, last_name: 'Jones') }

  describe '#execute' do
    let(:expected_params) do
      {
        company_name: 'Gitlab',
        first_name: user.first_name,
        last_name: user.last_name,
        phone_number: '1111111111',
        country: 'US',
        state: 'CA',
        glm_content: 'free-billing',
        glm_source: 'about.gitlab.com',
        work_email: user.email,
        uid: user.id,
        setup_for_company: nil,
        skip_email_confirmation: true,
        gitlab_com_trial: true,
        provider: 'gitlab',
        opt_in: true
      }
    end

    let(:company_params) { { trial_user: ActionController::Parameters.new(expected_params).permit! } }

    subject(:execute) { described_class.new.execute(company_params) }

    it 'successfully creates a trial' do
      allow(Gitlab::SubscriptionPortal::Client)
        .to receive(:generate_trial_lead)
        .with(company_params)
        .and_return({ success: true })

      expect(execute).to be_success
    end

    it 'errors while creating trial' do
      allow(Gitlab::SubscriptionPortal::Client)
        .to receive(:generate_trial_lead)
        .and_return({ success: false, data: { errors: '_fail_' } })

      expect(execute).to be_error.and have_attributes(message: '_fail_')
    end

    context 'when the params break the trial_lead request contract' do
      let(:expected_params) { super().except(:first_name).merge(state: ' ', unknown_param: true) }
      let(:message) do
        'Params do not match the CustomersDot trial_lead request contract: ' \
          'object at root is missing required properties: first_name; ' \
          'object property at `/unknown_param` is a disallowed additional property; ' \
          'string at `/state` does not match pattern: \S'
      end

      it 'raises in development and test without calling CustomersDot' do
        expect(Gitlab::SubscriptionPortal::Client).not_to receive(:generate_trial_lead)

        expect { execute }.to raise_error(GitlabSubscriptions::PortalRequestParams::ViolationError, message)
      end

      it 'reports the violations and still sends the lead in production' do
        allow(Gitlab::ErrorTracking).to receive(:should_raise_for_dev?).and_return(false)
        expect(Gitlab::ErrorTracking).to receive(:track_and_raise_for_dev_exception).with(
          an_instance_of(GitlabSubscriptions::PortalRequestParams::ViolationError)
            .and(having_attributes(message: message)),
          contract: :trial_lead
        ).and_call_original
        expect(Gitlab::SubscriptionPortal::Client)
          .to receive(:generate_trial_lead).with(company_params).and_return({ success: true })

        expect(execute).to be_success
      end
    end
  end
end
