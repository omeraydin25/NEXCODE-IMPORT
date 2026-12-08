# frozen_string_literal: true

# Requires a context containing:
# - user: the signed-in user
# - send_update(step): a method that sends the welcome update request for the given step
RSpec.shared_examples 'welcome step with namespace create rate limits' do |service_class:, keys_by_step:|
  context 'with the namespace create rate limits', :clean_gitlab_redis_rate_limiting do
    let(:all_keys) { keys_by_step.values.flatten.uniq }

    before do
      allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?).and_call_original
      allow_next_instance_of(service_class) do |service|
        allow(service).to receive(:execute)
          .and_return(ServiceResponse.error(message: 'Not found', reason: service_class::NOT_FOUND))
      end
    end

    it 'covers every step the service limits' do
      expect(keys_by_step.reject { |_step, keys| keys.empty? }).to eq(service_class::RATE_LIMIT_KEYS)
    end

    keys_by_step.values.flatten.uniq.each do |key|
      step = keys_by_step.find { |_step, keys| keys.include?(key) }.first

      it "shares the #{key} budget with the other create pages", :freeze_time do
        stub_application_setting(group_create_limit: 1, project_create_limit: 1)
        # Same call the group, project and trial pages make through check_rate_limit!
        Gitlab::ApplicationRateLimiter::LabkitAdapter::SupportedRateLimits.limit_for(key).times do
          Gitlab::ApplicationRateLimiter.throttled?(key, scope: { user: user })
        end

        send_update(step)

        expect(response).to have_gitlab_http_status(:too_many_requests)
      end
    end

    keys_by_step.each do |step, keys|
      context "with the #{step} step" do
        it 'counts each limit of the step once', :aggregate_failures do
          keys.each do |key|
            expect(Gitlab::ApplicationRateLimiter).to receive(:throttled?)
              .with(key, scope: { user: user }).once.and_call_original
          end

          (all_keys - keys).each do |key|
            expect(Gitlab::ApplicationRateLimiter).not_to receive(:throttled?).with(key, any_args)
          end

          send_update(step)

          expect(response).to have_gitlab_http_status(:not_found)
        end

        keys.each_with_index do |key, index|
          context "when over the #{key} limit" do
            before do
              allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?)
                .with(key, scope: { user: user }).and_return(true)
            end

            it 'responds with too many requests before the later limits and the service', :aggregate_failures do
              keys.drop(index + 1).each do |later_key|
                expect(Gitlab::ApplicationRateLimiter).not_to receive(:throttled?).with(later_key, any_args)
              end

              expect(service_class).not_to receive(:new)

              send_update(step)

              expect(response).to have_gitlab_http_status(:too_many_requests)
              expect(response.body).to eq(Gitlab::ApplicationRateLimiter.throttled_error_message)
            end

            context 'when enforce_onboarding_namespace_create_rate_limit is disabled' do
              before do
                stub_feature_flags(enforce_onboarding_namespace_create_rate_limit: false)
              end

              it 'logs the request and still calls the service', :aggregate_failures do
                allow(Gitlab::AuthLogger).to receive(:error)

                send_update(step)

                expect(Gitlab::AuthLogger).to have_received(:error).with(
                  hash_including(
                    message: 'Application_Rate_Limiter_Request', env: :"#{key}_request_limit", user_id: user.id
                  )
                )
                expect(response).to have_gitlab_http_status(:not_found)
              end
            end
          end
        end
      end
    end

    context 'with an unknown step' do
      it 'counts no limit and leaves the step to the service', :aggregate_failures do
        all_keys.each do |key|
          expect(Gitlab::ApplicationRateLimiter).not_to receive(:throttled?).with(key, any_args)
        end

        send_update('unknown')

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end
  end
end
