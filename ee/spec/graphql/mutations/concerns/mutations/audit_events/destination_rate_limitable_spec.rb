# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Mutations::AuditEvents::DestinationRateLimitable, :clean_gitlab_redis_rate_limiting, :freeze_time,
  feature_category: :audit_events do
  let_it_be(:user) { create(:user) }

  # Registered at 10 requests per minute per user.
  let(:limit) { 10 }
  let(:request) { ActionDispatch::Request.new(Rack::MockRequest.env_for('/api/graphql', method: 'POST')) }
  let(:context) { { current_user: user, request: request } }

  let(:rate_limited_class) do
    mod = described_class

    Class.new do
      include mod

      attr_reader :context

      def initialize(context)
        @context = context
      end

      def current_user
        context[:current_user]
      end

      def check
        destination_rate_limited?
      end
    end
  end

  def limited?
    rate_limited_class.new(context).check
  end

  describe '#destination_rate_limited?' do
    context 'when the context has a request' do
      it 'is false until the limit is reached, then logs the throttled request to the auth log' do
        expect(Gitlab::AuthLogger).to receive(:error).once.with(
          hash_including(
            message: 'Application_Rate_Limiter_Request',
            env: :audit_event_streaming_destination_mutation_request_limit,
            user_id: user.id,
            username: user.username,
            path: '/api/graphql'
          )
        )

        limit.times { expect(limited?).to be(false) }
        expect(limited?).to be(true)
      end
    end

    context 'when the context has no request' do
      let(:context) { { current_user: user } }

      it 'applies the limit and logs the throttled call to the auth log' do
        expect(Gitlab::AuthLogger).to receive(:error).once.with(
          message: 'Application_Rate_Limiter_Request',
          env: :audit_event_streaming_destination_mutation_request_limit,
          Labkit::Fields::GL_USER_ID => user.id,
          Labkit::Fields::GL_USER_NAME => user.username
        )

        limit.times { expect(limited?).to be(false) }
        expect(limited?).to be(true)
      end
    end
  end
end
