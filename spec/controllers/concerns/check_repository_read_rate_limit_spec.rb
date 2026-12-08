# frozen_string_literal: true

require 'spec_helper'

RSpec.describe CheckRepositoryReadRateLimit, feature_category: :source_code_management do
  let_it_be(:project) { create(:project) }
  let(:request) do
    instance_double(ActionDispatch::Request, ip: '192.0.2.1', get_header: nil)
  end

  let(:controller_class) do
    Class.new do
      include CheckRateLimit
      include CheckRepositoryReadRateLimit

      attr_reader :request, :current_user

      def initialize(request, current_user)
        @request = request
        @current_user = current_user
      end

      def performed?
        false
      end

      def render(**args); end
    end
  end

  describe '#check_repository_read_rate_limit!' do
    before do
      allow(::Gitlab::ApplicationRateLimiter).to receive(:throttled_request?).and_return(false)
    end

    context 'when authenticated' do
      let_it_be(:user) { create(:user) }

      subject(:controller) { controller_class.new(request, user) }

      it 'checks only the per-user rule scoped to the current user', :aggregate_failures do
        expect(::Gitlab::ApplicationRateLimiter).to receive(:throttled_request?)
          .with(request, user, :repository_read, scope: { user: user }).and_return(false)
        expect(::Gitlab::ApplicationRateLimiter).not_to receive(:throttled_request?)
          .with(anything, anything, :repository_read_unauthenticated, any_args)
        expect(::Gitlab::ApplicationRateLimiter).not_to receive(:throttled_request?)
          .with(anything, anything, :repository_read_unauthenticated_namespace, any_args)

        controller.send(:check_repository_read_rate_limit!, project)
      end
    end

    context 'when unauthenticated' do
      subject(:controller) { controller_class.new(request, nil) }

      it 'checks the per-IP rule and the per-namespace rule', :aggregate_failures do
        expect(::Gitlab::ApplicationRateLimiter).to receive(:throttled_request?)
          .with(request, nil, :repository_read_unauthenticated,
            scope: { ip: '192.0.2.1' }).and_return(false)
        expect(::Gitlab::ApplicationRateLimiter).to receive(:throttled_request?)
          .with(request, nil, :repository_read_unauthenticated_namespace,
            scope: { namespace: project.root_ancestor }).and_return(false)

        controller.send(:check_repository_read_rate_limit!, project)
      end

      it 'does not run the per-namespace check once the per-IP check has responded', :aggregate_failures do
        allow(controller).to receive(:performed?).and_return(true)

        expect(::Gitlab::ApplicationRateLimiter).to receive(:throttled_request?)
          .with(request, nil, :repository_read_unauthenticated, any_args).and_return(true)
        expect(::Gitlab::ApplicationRateLimiter).not_to receive(:throttled_request?)
          .with(anything, anything, :repository_read_unauthenticated_namespace, any_args)

        controller.send(:check_repository_read_rate_limit!, project)
      end
    end
  end

  describe 'end-to-end behavior', :clean_gitlab_redis_rate_limiting do
    subject(:controller) { controller_class.new(request, nil) }

    before do
      allow(::Gitlab::ApplicationRateLimiter).to receive(:log_request)
    end

    context 'when enforcing (flag enabled)' do
      context 'when all limits are disabled (default 0)' do
        it 'never renders a throttled response' do
          expect(controller).not_to receive(:render)

          3.times { controller.send(:check_repository_read_rate_limit!, project) }
        end
      end

      context 'when the per-namespace limit is enabled via the instance-wide setting' do
        before do
          stub_application_setting(repository_read_request_limit_unauthenticated_per_namespace: 1)
        end

        it 'renders a throttled response once the cap is exceeded', :aggregate_failures do
          expect(controller).to receive(:render)
            .with(plain: anything, status: :too_many_requests).at_least(:once)

          3.times { controller.send(:check_repository_read_rate_limit!, project) }
        end
      end
    end

    context 'when observing (flag disabled, default)', :request_store do
      before do
        stub_feature_flags(enforce_repository_read_rate_limit: false)
        stub_application_setting(repository_read_request_limit_unauthenticated_per_namespace: 1)
      end

      it 'does not render but records the log rule once the cap is exceeded', :aggregate_failures do
        expect(controller).not_to receive(:render)

        3.times { controller.send(:check_repository_read_rate_limit!, project) }

        expect(::Gitlab::Instrumentation::RateLimitState.payload[:rate_limit_state]).to include(
          'applimiter_repository_read_unauthenticated_namespace:limit_repository_reads_by_namespace_log:log'
        )
      end
    end
  end
end
