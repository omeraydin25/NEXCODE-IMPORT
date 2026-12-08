# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Geo::HealthCheck::Logical, feature_category: :geo_replication do
  using RSpec::Parameterized::TableSyntax

  subject(:logical) { described_class.new(health_check) }

  let(:pending_migration_databases) { [] }
  let(:health_check) do
    instance_double(Gitlab::Geo::HealthCheck, pending_migration_databases: pending_migration_databases)
  end

  let(:subscribed) { true }
  let(:problems) { [] }
  let(:subscriber_status) do
    instance_double(
      Gitlab::Geo::LogicalReplication::SubscriberStatus,
      subscribed?: subscribed, problems: problems, lag_seconds: 900, status_fields: { a: 1 }
    )
  end

  let(:disabled_problem) do
    format(Gitlab::Geo::LogicalReplication::SubscriberStatus::PROBLEMS[:disabled],
      name: 'geo_subscription', db: 'main')
  end

  before do
    allow(Gitlab::Geo::LogicalReplication::SubscriberStatus).to receive(:new).and_return(subscriber_status)
  end

  describe '#enabled?' do
    where(:subscribed, :result) do
      true  | true
      false | false
    end

    with_them do
      it { expect(logical.enabled?).to eq(result) }
    end
  end

  describe '#working?' do
    where(:subscribed, :problems, :result) do
      false | []          | false
      false | ['problem'] | false
      true  | ['problem'] | false
      true  | []          | true
    end

    with_them do
      it 'is true only with a main subscription and no problems' do
        expect(logical.working?).to eq(result)
      end
    end
  end

  describe '#lag_seconds' do
    it 'returns the subscriber lag' do
      expect(logical.lag_seconds).to eq(900)
    end

    context 'when reading the subscriber status fails' do
      let(:error) { ActiveRecord::StatementInvalid.new('permission denied for table pg_subscription_rel') }

      before do
        allow(subscriber_status).to receive(:lag_seconds).and_raise(error)
      end

      it 'tracks the exception and returns nil' do
        expect(Gitlab::ErrorTracking).to receive(:track_exception).with(error)

        expect(logical.lag_seconds).to be_nil
      end
    end

    context 'when the subscriber status raises a non-database error' do
      before do
        allow(subscriber_status).to receive(:lag_seconds).and_raise(RuntimeError, 'boom')
      end

      it 'propagates the error' do
        expect { logical.lag_seconds }.to raise_error(RuntimeError, 'boom')
      end
    end
  end

  describe '#problems' do
    context 'when the subscription is healthy' do
      it 'is empty' do
        expect(logical.problems).to be_empty
      end
    end

    context 'when there is no subscription' do
      let(:subscribed) { false }

      it 'returns the no subscription message' do
        expect(logical.problems).to eq([described_class::NO_SUBSCRIPTION_MESSAGE])
      end

      context 'with a problem on another database' do
        let(:problems) do
          [format(Gitlab::Geo::LogicalReplication::SubscriberStatus::PROBLEMS[:disabled],
            name: 'geo_subscription_ci', db: 'ci')]
        end

        it 'returns only the no subscription message' do
          expect(logical.problems).to eq([described_class::NO_SUBSCRIPTION_MESSAGE])
        end
      end
    end

    context 'when the subscription has problems' do
      let(:problems) { [disabled_problem] }

      it 'returns them' do
        expect(logical.problems).to eq([disabled_problem])
      end
    end

    context 'when databases have pending migrations' do
      let(:pending_migration_databases) { [:main, :ci] }
      let(:pending_migrations_message) do
        "Databases with pending migrations: main, ci.\nYou may have to run `gitlab-rake db:migrate` on the secondary."
      end

      it 'returns only the pending migrations message, without reading the catalogs' do
        expect(Gitlab::Geo::LogicalReplication::SubscriberStatus).not_to receive(:new)

        expect(logical.problems).to eq([pending_migrations_message])
      end

      context 'when there is no subscription' do
        let(:subscribed) { false }

        it 'returns the pending migrations message' do
          expect(logical.problems).to eq([pending_migrations_message])
        end
      end
    end
  end

  describe '#fix_hints' do
    context 'without a main subscription' do
      let(:subscribed) { false }

      it 'says how to create the subscription' do
        expect(logical.fix_hints).to eq([described_class::CREATE_SUBSCRIPTION_HINT])
      end
    end

    context 'without a main subscription and a problem on another database' do
      let(:subscribed) { false }
      let(:problems) { [disabled_problem] }
      let(:disabled_problem) do
        format(Gitlab::Geo::LogicalReplication::SubscriberStatus::PROBLEMS[:disabled],
          name: 'geo_subscription_ci', db: 'ci')
      end

      it 'says how to create the subscription, then lists the problem' do
        expect(logical.fix_hints).to eq([described_class::CREATE_SUBSCRIPTION_HINT, disabled_problem])
      end
    end

    context 'with a main subscription' do
      let(:problems) { ['lagging', 'worker down'] }

      it 'lists the subscriber problems' do
        expect(logical.fix_hints).to eq(['lagging', 'worker down'])
      end
    end
  end

  describe '#help_page_url' do
    it { expect(logical.help_page_url).to be_nil }
  end

  describe '#status_fields' do
    it 'returns the subscriber status fields' do
      expect(logical.status_fields).to eq({ a: 1 })
    end
  end

  describe '#subscriber_status' do
    it 'builds the status once' do
      2.times { logical.subscriber_status }

      expect(Gitlab::Geo::LogicalReplication::SubscriberStatus).to have_received(:new).once
    end
  end
end
