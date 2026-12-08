# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Subscriptions::BaseSubscription, feature_category: :system_access do
  include GraphqlHelpers

  describe '#initialize' do
    let(:context) do
      query = GraphQL::Query.new(empty_schema, document: nil, context: {}, variables: {})

      GraphQL::Query::Context.new(
        query: query,
        values: { current_user: current_user, access_token: access_token }
      )
    end

    subject(:build_subscription) { resolver_instance(described_class, ctx: context) }

    context 'when current_user and access_token are present' do
      let(:current_user) { instance_double(User) }
      let(:access_token) { instance_double(PersonalAccessToken) }

      it 'resets both so stale membership or token scope is not used for authorization' do
        expect(current_user).to receive(:reset)
        expect(access_token).to receive(:reset)

        build_subscription
      end
    end

    context 'when current_user is nil' do
      let(:current_user) { nil }
      let(:access_token) { instance_double(PersonalAccessToken) }

      it 'does not attempt to reset the user' do
        expect(access_token).to receive(:reset)

        expect { build_subscription }.not_to raise_error
      end
    end

    context 'when access_token is nil' do
      let(:current_user) { instance_double(User) }
      let(:access_token) { nil }

      it 'resets the user and does not attempt to reset the token' do
        expect(current_user).to receive(:reset)

        expect { build_subscription }.not_to raise_error
      end
    end

    context 'when access_token does not respond to reset' do
      let(:current_user) { instance_double(User) }
      let(:access_token) { Object.new }

      it 'does not attempt to reset the token' do
        expect(current_user).to receive(:reset)

        expect { build_subscription }.not_to raise_error
      end
    end
  end

  describe '.rate_limit' do
    let(:subscription_class) { Class.new(described_class) }
    let(:object) { instance_double(Project, id: 1) }

    it 'has no policy without a declared rate limit' do
      expect(subscription_class.rate_limit_policy).to be_nil
    end

    context 'with a declared rate limit' do
      before do
        subscription_class.rate_limit(:ci_pipeline_statuses_subscription,
          scope: ->(_args, project) { { project: project } })
      end

      it 'checks the limit with the scope built from the trigger' do
        expect(Gitlab::ApplicationRateLimiter).to receive(:throttled?)
          .with(:ci_pipeline_statuses_subscription, scope: { project: object })
          .and_return(true)

        expect(subscription_class.rate_limit_policy.throttled?({}, object)).to be(true)
      end

      it 'is inherited by a subclass' do
        expect(Class.new(subscription_class).rate_limit_policy).to be(subscription_class.rate_limit_policy)
      end

      it 'is not changed by a subclass that declares its own limit' do
        policy = subscription_class.rate_limit_policy

        Class.new(subscription_class).rate_limit(:ci_job_processed_subscription, scope: ->(_args, _object) { {} })

        expect(subscription_class.rate_limit_policy).to be(policy)
      end

      it 'is not set on the base class' do
        expect(described_class.rate_limit_policy).to be_nil
      end
    end
  end

  describe '.coalesce' do
    let(:subscription_class) { Class.new(described_class) }

    it 'has no policy without a declaration' do
      expect(subscription_class.coalesce_policy).to be_nil
    end

    it 'rejects a window that is not a positive duration', :aggregate_failures do
      expect { subscription_class.coalesce(window: 0) }.to raise_error(ArgumentError)
      expect { subscription_class.coalesce(window: -1.second) }.to raise_error(ArgumentError)
      expect { subscription_class.coalesce(window: '1') }.to raise_error(ArgumentError)
    end

    it 'uses a window of 500 milliseconds by default' do
      subscription_class.coalesce

      expect(subscription_class.coalesce_policy.window).to eq(0.5.seconds)
    end

    context 'with a declared window' do
      before do
        subscription_class.coalesce(window: 2.seconds)
      end

      it 'stores the window' do
        expect(subscription_class.coalesce_policy.window).to eq(2.seconds)
      end

      it 'is inherited by a subclass' do
        expect(Class.new(subscription_class).coalesce_policy.window).to eq(2.seconds)
      end

      it 'is not changed by a subclass that declares its own window' do
        Class.new(subscription_class).coalesce(window: 5.seconds)

        expect(subscription_class.coalesce_policy.window).to eq(2.seconds)
      end

      it 'is not set on the base class' do
        expect(described_class.coalesce_policy).to be_nil
      end
    end
  end

  describe '.cap' do
    let(:subscription_class) { Class.new(described_class) }

    it 'has no policy without a declaration' do
      expect(subscription_class.cap_policy).to be_nil
    end

    it 'stores the limits' do
      subscription_class.cap(per_scope: 2, per_user: 5)

      expect(subscription_class.cap_policy).to have_attributes(per_scope: 2, per_user: 5)
    end

    it 'is not set on the base class' do
      subscription_class.cap(per_scope: 2, per_user: 5)

      expect(described_class.cap_policy).to be_nil
    end
  end

  describe '#authorized?' do
    let(:context) do
      query = GraphQL::Query.new(empty_schema, document: nil, context: {}, variables: {})

      GraphQL::Query::Context.new(query: query, values: { current_user: nil, access_token: nil })
    end

    it 'raises Gitlab::AbstractMethodError' do
      subscription = resolver_instance(described_class, ctx: context)

      expect { subscription.authorized? }.to raise_error(Gitlab::AbstractMethodError)
    end
  end

  describe '#enforce_cap!', :clean_gitlab_redis_shared_state do
    let_it_be(:user) { create(:user) }

    let(:claims) { [] }
    let(:context) do
      query = GraphQL::Query.new(empty_schema, document: nil, context: {}, variables: {})

      GraphQL::Query::Context.new(query: query, values: { current_user: user, cap_claims: claims })
    end

    let(:field) { instance_double(GraphQL::Schema::Field) }
    let(:subscription_class) { Class.new(described_class) { graphql_name 'SomeSubscription' } }

    subject(:subscription) { subscription_class.new(object: nil, context: context, field: field) }

    def enforce(scope_id = 1)
      subscription.send(:enforce_cap!, scope_id)
    end

    context 'without a declared cap' do
      it 'does nothing' do
        expect(Gitlab::Graphql::Subscriptions::CapStore).not_to receive(:claim)

        enforce
      end
    end

    context 'with a declared cap' do
      before do
        subscription_class.cap(per_scope: 1, per_user: 2)
      end

      it 'records the claim of a granted subscription' do
        expect { enforce }.to change { claims.size }.by(1)
      end

      context 'when the context has nowhere to record claims' do
        let(:claims) { nil }

        it 'does not claim a slot' do
          expect(Gitlab::Graphql::Subscriptions::CapStore).not_to receive(:claim)

          expect { 3.times { enforce } }.not_to raise_error
        end
      end

      it 'rejects the subscription over the cap and counts it', :aggregate_failures do
        enforce

        expect(Gitlab::Graphql::Subscriptions::RejectedSubscriptions)
          .to receive(:count).with('someSubscription', :session_cap_exceeded)
        expect { enforce }.to raise_error(GraphQL::ExecutionError, described_class::CAP_ERROR_MESSAGE)
        expect(claims.size).to eq(1)
      end

      it 'rejects when the user has too many subscriptions across scopes' do
        enforce(1)
        enforce(2)

        expect { enforce(3) }.to raise_error(GraphQL::ExecutionError)
      end

      it 'frees the slot when the claims are released' do
        enforce
        Gitlab::Graphql::Subscriptions::CapStore.release(claims)

        expect { enforce }.not_to raise_error
      end
    end
  end
end
