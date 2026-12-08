# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Onboarding::CreateIterableTriggerService, feature_category: :onboarding do
  let(:params) { { work_email: 'work@email.com', opt_in: true } }

  describe '#execute', :saas do
    context 'when sending iterable call' do
      before do
        allow(Gitlab::SubscriptionPortal::Client).to receive(:generate_iterable)
                                                 .with(params)
                                                 .and_return(response)
      end

      context 'when successful' do
        let(:response) { { success: true } }

        it 'returns success: true' do
          result = subject.execute(params)

          expect(result.success?).to be(true)
        end
      end

      context 'when unsuccessful' do
        let(:response) { { success: false } }

        it 'returns success: false with errors' do
          result = subject.execute(params)

          expect(result.success?).to be(false)
          expect(result.reason).to eq(:submission_failed)
          expect(result.errors).to match(['Submission failed'])
          expect(result.payload).to eq(cdot_status: nil, cdot_unavailable: false)
        end
      end

      context 'when CustomersDot is unavailable' do
        let(:response) { { success: false, status: 503, unavailable: true } }

        it 'passes the status and outage marker on' do
          result = subject.execute(params)

          expect(result.payload).to eq(cdot_status: 503, cdot_unavailable: true)
        end
      end
    end

    context 'when the params break the iterable_lead request contract' do
      let(:params) { { opt_in: true, unknown_param: true } }
      let(:message) do
        'Params do not match the CustomersDot iterable_lead request contract: ' \
          'object at root is missing required properties: work_email; ' \
          'object property at `/unknown_param` is a disallowed additional property'
      end

      it 'raises in development and test without calling CustomersDot' do
        expect(Gitlab::SubscriptionPortal::Client).not_to receive(:generate_iterable)

        expect { subject.execute(params) }
          .to raise_error(GitlabSubscriptions::PortalRequestParams::ViolationError, message)
      end

      it 'reports the violations and still sends the iterable in production' do
        allow(Gitlab::ErrorTracking).to receive(:should_raise_for_dev?).and_return(false)
        expect(Gitlab::ErrorTracking).to receive(:track_and_raise_for_dev_exception).with(
          an_instance_of(GitlabSubscriptions::PortalRequestParams::ViolationError)
            .and(having_attributes(message: message)),
          contract: :iterable_lead
        ).and_call_original
        expect(Gitlab::SubscriptionPortal::Client)
          .to receive(:generate_iterable).with(params).and_return({ success: true })

        expect(subject.execute(params)).to be_success
      end
    end

    context 'when iterable call fails with an error message from the client' do
      let(:error_message) { 'some error' }

      it 'returns an error' do
        response = Net::HTTPUnprocessableEntity.new(1.0, '422', 'Error')

        gitlab_http_response = instance_double(
          HTTParty::Response,
          code: response.code,
          parsed_response: { errors: error_message }.stringify_keys,
          response: response,
          body: {},
          headers: nil
        )

        # going deeper than usual here to verify the API doesn't change and break
        # this area that relies on symbols for `error`
        allow(Gitlab::HTTP).to receive(:post).and_return(gitlab_http_response)
        result = subject.execute(params)

        expect(result.success?).to be(false)
        expect(result.reason).to eq(:submission_failed)
        expect(result.errors).to match([error_message])
      end
    end
  end
end
