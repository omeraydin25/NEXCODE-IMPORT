# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Geo::VerifiableModel, feature_category: :geo_replication do
  include ::EE::GeoHelpers

  context 'with a dummy model and its state table' do
    before_all do
      create_dummy_verifiable_model_tables
    end

    after(:all) do
      drop_dummy_verifiable_model_tables
    end

    before do
      stub_dummy_replicator_class(model_class: 'DummyVerifiableModel')
      stub_dummy_verifiable_model_class
    end

    subject { DummyVerifiableModel.new }

    describe '.verification_state_model_key' do
      it 'returns the primary key of the state model' do
        expect(subject.class.verification_state_model_key).to eq(DummyVerifiableModelState.primary_key)
      end
    end

    describe '.active_record_state_association' do
      it 'returns the association for the state table' do
        expect(subject.class.active_record_state_association.name).to eq(:dummy_verifiable_model_state)
      end
    end

    context 'when the model does not define its state class or state object' do
      let(:model_class) do
        Class.new(ApplicationRecord) do
          self.table_name = '_test_dummy_verifiable_models'

          include ::Geo::VerifiableModel
        end
      end

      it 'raises NotImplementedError from .verification_state_table_class' do
        expect { model_class.verification_state_table_class }.to raise_error(NotImplementedError)
      end

      it 'raises NotImplementedError from #verification_state_object' do
        expect { model_class.new.verification_state_object }.to raise_error(NotImplementedError)
      end
    end

    describe '#in_verifiables?' do
      it 'returns true when the verifiables scope includes the instance' do
        subject.save!

        expect(subject.in_verifiables?).to be(true)
      end

      it 'returns false when the verifiables scope does not include the instance' do
        expect(subject.in_verifiables?).to be(false)
      end
    end

    describe '.available_verifiables' do
      before do
        stub_primary_site
        allow(Gitlab::Geo::Replicator).to receive_messages(verification_enabled?: true, replication_enabled?: true)

        subject.save!
      end

      it 'returns records that have verification state records' do
        expect(subject.class.available_verifiables).to include(subject)
      end

      it 'joins the state table' do
        expect(subject.class.available_verifiables.to_sql)
          .to include('JOIN "_test_dummy_verifiable_model_states"')
      end

      it 'is chainable with other scopes' do
        expect { subject.class.available_verifiables.where(id: 1) }
          .not_to raise_error
      end

      context 'when the record has no state row' do
        before do
          DummyVerifiableModelState.delete_all
        end

        it 'excludes the record' do
          expect(subject.class.where(id: subject.id)).to exist
          expect(subject.class.available_verifiables).to be_empty
        end
      end
    end

    describe '.with_verification_state' do
      before do
        stub_primary_site
        allow(Gitlab::Geo::Replicator).to receive_messages(verification_enabled?: true, replication_enabled?: true)

        subject.save!
      end

      it 'returns records whose state row has the given state' do
        subject.verification_started!
        subject.verification_failed_with_message!('Test')

        expect(subject.class.with_verification_state(:verification_failed)).to contain_exactly(subject)
        expect(subject.class.with_verification_state(:verification_succeeded)).to be_empty
      end

      it 'filters on the state table' do
        expect(subject.class.with_verification_state(:verification_pending).to_sql)
          .to include(
            'JOIN "_test_dummy_verifiable_model_states"',
            '"_test_dummy_verifiable_model_states"."verification_state" = 0'
          )
      end

      it 'raises for an unknown state' do
        expect { subject.class.with_verification_state(:verification_bogus) }.to raise_error(KeyError)
      end
    end
  end

  context 'when using the with_state_details scope' do
    where(model_classes: Gitlab::Geo::ModelMapper.available_models)
    with_them do
      let(:factory) { factory_name(model_classes) }

      it 'prevents n+1 queries' do
        create_list(factory, 4)

        expect { model_classes.with_state_details.all.map(&:verification_state) }
          .not_to exceed_query_limit(2)
      end
    end
  end
end
