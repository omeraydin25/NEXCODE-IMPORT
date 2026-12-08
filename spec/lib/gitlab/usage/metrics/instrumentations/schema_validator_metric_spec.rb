# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Usage::Metrics::Instrumentations::SchemaValidatorMetric, feature_category: :database do
  let(:validator_class) { Gitlab::Schema::Validation::Validators::MissingIndexes }
  let(:validator) { instance_double(validator_class, execute: inconsistencies) }
  let(:inconsistency_class) { Gitlab::Schema::Validation::Inconsistency }
  let(:inconsistencies) { [instance_double(inconsistency_class, object_name: 'index_1', type: validator_class.name)] }

  def metric(validator:)
    described_class.new(time_frame: 'none', options: { validator: validator })
  end

  before do
    allow(validator_class).to receive(:new).and_return(validator)
  end

  describe '#value' do
    it_behaves_like 'a correct instrumented metric value',
      { time_frame: 'none', options: { validator: 'missing_indexes' } } do
      let(:expected_value) { true }
    end

    it 'runs only the requested validator against db/structure.sql and the main database without a request store' do
      expect(Gitlab::Schema::Validation::Sources::StructureSql).to receive(:new)
        .with(Rails.root.join('db/structure.sql')).and_call_original
      expect(Gitlab::Schema::Validation::Sources::Database).to receive(:new)
        .with(Gitlab::Database.database_base_models[Gitlab::Database::MAIN_DATABASE_NAME].connection)
        .and_call_original
      expect(Gitlab::Schema::Validation::Validators::ExtraIndexes).not_to receive(:new)

      metric(validator: 'missing_indexes').value
    end

    context 'when the validator finds no inconsistency' do
      let(:inconsistencies) { [] }

      it 'is false' do
        expect(metric(validator: 'missing_indexes').value).to be(false)
      end
    end

    context 'when the only inconsistency is an expected one' do
      let(:validator_class) { Gitlab::Schema::Validation::Validators::ExtraTriggers }
      let(:inconsistencies) do
        [instance_double(inconsistency_class, object_name: 'gitlab_schema_write_trigger_for_users',
          type: validator_class.name)]
      end

      it 'is false' do
        expect(metric(validator: 'extra_triggers').value).to be(false)
      end
    end

    it 'runs the validator with replica fallback for ambiguous queries' do
      Gitlab::Database::LoadBalancing::SessionMap.clear_session
      session = Gitlab::Database::LoadBalancing::SessionMap.current(ApplicationRecord.load_balancer)

      expect(validator).to receive(:execute) do
        expect(session.fallback_to_replicas_for_ambiguous_queries?).to be(true)

        inconsistencies
      end

      metric(validator: 'missing_indexes').value
    end

    context 'when the validator fails' do
      before do
        allow(Gitlab::ErrorTracking).to receive(:should_raise_for_dev?).and_return(false)
        allow(validator).to receive(:execute).and_raise(ActiveRecord::StatementInvalid)
      end

      it 'reports the fallback instead of false' do
        expect(metric(validator: 'missing_indexes').value).to eq(described_class::FALLBACK)
      end
    end

    context 'with a request store', :request_store do
      let(:other_validators) do
        (described_class::VALIDATORS.values - [validator_class]).index_with do |other_validator_class|
          instance_double(other_validator_class, execute: [])
        end
      end

      let(:validators) { other_validators.merge(validator_class => validator) }

      def values_of_all_metrics
        described_class::VALIDATORS.keys.index_with { |name| metric(validator: name).value }
      end

      before do
        other_validators.each do |other_validator_class, other_validator|
          allow(other_validator_class).to receive(:new).and_return(other_validator)
        end
      end

      it 'parses db/structure.sql and runs each validator once for all metrics' do
        expect(Gitlab::Schema::Validation::Sources::StructureSql).to receive(:new).once.and_call_original

        expect(values_of_all_metrics).to eq(
          described_class::VALIDATORS.keys.index_with { |name| name == 'missing_indexes' }
        )
        expect(validators.values).to all(have_received(:execute).once)
      end

      # MissingIndexes runs in the middle of the list, so this also covers the validators after it.
      context 'when one validator fails' do
        before do
          allow(Gitlab::ErrorTracking).to receive(:should_raise_for_dev?).and_return(false)
          allow(validator).to receive(:execute).and_raise(ActiveRecord::StatementInvalid)
        end

        it 'reports the fallback only for the metric of that validator' do
          expect(values_of_all_metrics).to eq(
            described_class::VALIDATORS.keys.index_with do |name|
              name == 'missing_indexes' ? described_class::FALLBACK : false
            end
          )
          expect(validators.values).to all(have_received(:execute).once)
        end
      end
    end
  end

  describe 'the validator option' do
    it 'rejects a validator that does not exist' do
      expect { metric(validator: 'not_a_validator') }
        .to raise_error(ArgumentError, /\Aoption 'validator' must be one of: extra_tables, /)
    end
  end

  # A validator added to the gem without a definition would go unreported.
  describe 'metric definitions' do
    it 'has one definition per validator, named after it' do
      definitions = Gitlab::Usage::MetricDefinition.all
        .map(&:raw_attributes)
        .select { |attributes| attributes[:instrumentation_class] == 'SchemaValidatorMetric' }
        .map { |attributes| [attributes[:key_path], attributes.dig(:options, :validator)] }

      expect(definitions).to match_array(
        described_class::VALIDATORS.keys.map { |validator| ["settings.database.schema_#{validator}", validator] }
      )
    end
  end
end
