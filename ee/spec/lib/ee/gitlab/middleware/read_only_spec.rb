# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Middleware::ReadOnly, :geo, feature_category: :geo_replication do
  include DisallowRequestMatchers

  context 'when maintenance mode is on' do
    before do
      stub_maintenance_mode_setting(true)
    end

    it_behaves_like 'write access for a read-only GitLab (EE) instance in maintenance mode'
  end

  context 'when maintenance mode is not on' do
    before do
      stub_maintenance_mode_setting(false)
    end

    it_behaves_like 'write access for a read-only GitLab (EE) instance'
  end

  describe 'the Geo node update route' do
    using RSpec::Parameterized::TableSyntax

    include_context 'with a mocked GitLab instance'

    let(:fake_app) { ->(_env) { [200, { 'Content-Type' => 'text/plain' }, ['OK']] } }
    let(:node_update_path) { '/admin/geo/sites/1' }
    let(:subscription_names) { ['geo_subscription'] }

    before do
      stub_maintenance_mode_setting(false)
      allow(::Gitlab::Geo).to receive(:secondary?).and_return(true)
      allow(::ApplicationRecord.database).to receive(:recovery?).and_return(recovery)
      stub_feature_flags(geo_postgresql_replication_agnostic: flag)
      allow(::Gitlab::Geo::LogicalReplication).to receive(:subscription_names).and_return(subscription_names)
    end

    where(:description, :flag, :recovery, :subscription_names, :status, :subscription_reads) do
      'streaming standby'                | false | true  | []                   | 301 | 0
      'streaming failed over'            | false | false | []                   | 200 | 0
      'flag off on a writable secondary' | false | false | ['geo_subscription'] | 200 | 0
      'flag on, streaming standby'       | true  | true  | []                   | 301 | 0
      'LR subscriber, subscribed'        | true  | false | ['geo_subscription'] | 301 | 1
      'LR subscriber, subscription gone' | true  | false | []                   | 200 | 1
    end

    with_them do
      it 'allows the PATCH only once the database has failed over' do
        expect(request.patch(node_update_path).status).to eq(status)
        expect(::Gitlab::Geo::LogicalReplication)
          .to have_received(:subscription_names).exactly(subscription_reads).times
      end
    end

    context 'when the flag is off and the database check raises' do
      let(:flag) { false }
      let(:recovery) { false }

      before do
        allow(::ApplicationRecord.database).to receive(:recovery?).and_raise(ActiveRecord::ConnectionNotEstablished)
      end

      it 'lets the error propagate, as without the flag' do
        expect(::Gitlab::ErrorTracking).not_to receive(:track_exception)

        expect { request.patch(node_update_path) }.to raise_error(ActiveRecord::ConnectionNotEstablished)
      end
    end

    context 'when the subscription goes away between requests' do
      let(:flag) { true }
      let(:recovery) { false }

      before do
        allow(::Gitlab::Geo::LogicalReplication).to receive(:subscription_names).and_return(['geo_subscription'], [])
      end

      it 'does not memoize the subscription state' do
        request.patch(node_update_path)

        expect(readonly_middleware).to disallow_request

        request.patch(node_update_path)

        expect(readonly_middleware).not_to disallow_request
      end
    end

    context 'when reading the subscriptions fails' do
      let(:flag) { true }
      let(:recovery) { false }

      before do
        allow(::Gitlab::Geo::LogicalReplication).to receive(:subscription_names)
          .and_raise(ActiveRecord::StatementInvalid)
      end

      it 'lets the error propagate, like the database check' do
        expect { request.patch(node_update_path) }.to raise_error(ActiveRecord::StatementInvalid)
      end
    end

    context 'when this is the Geo primary' do
      let(:flag) { true }
      let(:recovery) { false }

      before do
        stub_maintenance_mode_setting(true)
        allow(::Gitlab::Geo).to receive(:secondary?).and_return(false)
      end

      it 'allows the route without reading subscriptions' do
        response = request.patch(node_update_path)

        expect(response).not_to be_redirect
        expect(readonly_middleware).not_to have_maintenance_mode_message
        expect(::Gitlab::Geo::LogicalReplication).not_to have_received(:subscription_names)
      end
    end

    context 'when the request is outside admin/geo' do
      let(:flag) { true }
      let(:recovery) { false }

      it 'does not read subscriptions' do
        request.patch('/test_request')

        expect(::Gitlab::Geo::LogicalReplication).not_to have_received(:subscription_names)
      end
    end
  end
end
