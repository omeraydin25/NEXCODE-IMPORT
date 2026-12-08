# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Mutations::RateLimitable, feature_category: :groups_and_projects do
  let_it_be(:user) { create(:user) }

  let(:request) { instance_double(ActionDispatch::Request) }
  let(:context) { { request: request } }
  let(:scope) { { user: user } }

  let(:mutation_class) do
    Class.new do
      include Gitlab::Graphql::Authorize::AuthorizeResource
      include Mutations::RateLimitable

      attr_reader :context, :current_user

      def initialize(context:, current_user:)
        @context = context
        @current_user = current_user
      end

      def call(key, scope:, **options)
        raise_if_rate_limited!(key, scope: scope, **options)
      end
    end
  end

  subject(:mutation) { mutation_class.new(context: context, current_user: user) }

  describe '#raise_if_rate_limited!' do
    it 'does not raise when the request is not throttled' do
      expect(Gitlab::ApplicationRateLimiter).to receive(:throttled_request?)
        .with(request, user, :project_star, scope: scope).and_return(false)

      expect { mutation.call(:project_star, scope: scope) }.not_to raise_error
    end

    it 'raises when the request is throttled' do
      expect(Gitlab::ApplicationRateLimiter).to receive(:throttled_request?)
        .with(request, user, :project_star, scope: scope).and_return(true)

      expect { mutation.call(:project_star, scope: scope) }
        .to raise_error(Gitlab::Graphql::Errors::ResourceNotAvailable)
    end

    it 'passes extra options such as cost through to the limiter' do
      expect(Gitlab::ApplicationRateLimiter).to receive(:throttled_request?)
        .with(request, user, :member_add_update, scope: scope, cost: 3).and_return(false)

      mutation.call(:member_add_update, scope: scope, cost: 3)
    end

    context 'without a request' do
      let(:context) { {} }

      it 'falls back to the limiter without a request' do
        expect(Gitlab::ApplicationRateLimiter).not_to receive(:throttled_request?)
        expect(Gitlab::ApplicationRateLimiter).to receive(:throttled?)
          .with(:project_star, scope: scope).and_return(true)

        expect { mutation.call(:project_star, scope: scope) }
          .to raise_error(Gitlab::Graphql::Errors::ResourceNotAvailable)
      end
    end
  end
end
