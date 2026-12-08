# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Usage::Metrics::Instrumentations::CollationVersionMismatchMetric, feature_category: :database do
  let(:connection) { Gitlab::Database.database_base_models[Gitlab::Database::MAIN_DATABASE_NAME].connection }
  let(:mismatched_collations) do
    [{ 'collation_name' => 'en_US.utf8', 'provider' => 'c', 'stored_version' => '2.28', 'actual_version' => '2.31' }]
  end

  before do
    allow(connection).to receive(:select_all).and_call_original
    allow(connection).to receive(:select_all)
      .with(Gitlab::Database::CollationChecker::COLLATION_VERSION_MISMATCH_QUERY)
      .and_return(mismatched_collations)
  end

  it_behaves_like 'a correct instrumented metric value', { time_frame: 'none' } do
    let(:expected_value) { true }
  end

  context 'when every collation matches the version the server provides' do
    let(:mismatched_collations) { [] }

    it_behaves_like 'a correct instrumented metric value', { time_frame: 'none' } do
      let(:expected_value) { false }
    end
  end

  it 'runs the query on the main database primary' do
    session = instance_double(Gitlab::Database::LoadBalancing::Session)
    on_primary = false

    allow(Gitlab::Database::LoadBalancing::SessionMap).to receive(:current)
      .with(connection.load_balancer).and_return(session)
    allow(session).to receive(:use_primary) do |&block|
      on_primary = true
      block.call
    ensure
      on_primary = false
    end

    expect(connection).to receive(:select_all)
      .with(Gitlab::Database::CollationChecker::COLLATION_VERSION_MISMATCH_QUERY) do
        expect(on_primary).to be(true)

        mismatched_collations
      end

    described_class.new(time_frame: 'none').value
  end

  context 'when the query fails' do
    before do
      allow(Gitlab::ErrorTracking).to receive(:should_raise_for_dev?).and_return(false)
      allow(connection).to receive(:select_all)
        .with(Gitlab::Database::CollationChecker::COLLATION_VERSION_MISMATCH_QUERY)
        .and_raise(ActiveRecord::StatementInvalid)
    end

    it 'reports the fallback instead of false' do
      expect(described_class.new(time_frame: 'none').value).to eq(described_class::FALLBACK)
    end
  end
end
