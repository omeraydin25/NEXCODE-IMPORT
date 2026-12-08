# frozen_string_literal: true

require "spec_helper"

RSpec.describe Ai::Catalog::ConcurrencyValidator, feature_category: :duo_agent_platform do
  using RSpec::Parameterized::TableSyntax

  let(:model) do
    Class.new do
      include ActiveModel::Model
      include ActiveModel::Validations

      attr_accessor :concurrency

      validates :concurrency, "ai/catalog/concurrency": true
    end
  end

  let(:revision_resolver) { ->(resource:) { resource } }

  describe '#validate_each' do
    subject(:record) { model.new(concurrency: ::Ai::Catalog::FoundationalFlow::Concurrency.new(concurrency)) }

    context 'without a concurrency' do
      subject(:record) { model.new(concurrency: nil) }

      it { is_expected.to be_valid }
    end

    context 'with a valid concurrency' do
      where(:case_name, :concurrency) do
        'no concurrency'       | nil
        'live statuses only'   | { live_statuses: %i[created running] }
        'string statuses'      | { live_statuses: %w[input_required] }
        'a revision resolver'  | { live_statuses: %i[created], revision_resolver: ref(:revision_resolver) }
        'superseding'          | { live_statuses: %i[created], revision_resolver: ref(:revision_resolver),
                                   supersede: true }
        'supersede turned off' | { live_statuses: %i[created], supersede: false }
        'a feature flag'       | { live_statuses: %i[created], feature_flag: :my_flag }
        'a flag name string'   | { live_statuses: %i[created], feature_flag: 'my_flag' }
      end

      with_them do
        it { is_expected.to be_valid }
      end
    end

    context 'with an invalid concurrency' do
      where(:concurrency, :errors) do
        %i[created] | { concurrency: ['must be a Hash'] }
        {}          | { 'concurrency.live_statuses': ['must be a non-empty Array'] }
        { live_statuses: [] } | { 'concurrency.live_statuses': ['must be a non-empty Array'] }
        { live_statuses: :created } | { 'concurrency.live_statuses': ['must be a non-empty Array'] }
        { live_statuses: %i[created thinking] } |
          { 'concurrency.live_statuses': ['contains unknown statuses: thinking'] }
        { live_statuses: %i[created], limit: 1 } | { concurrency: ['contains unknown keys: limit'] }
        { 'live_statuses' => %i[created] } | { concurrency: ['keys must be Symbols: live_statuses'] }
        { live_statuses: %i[created], supersede: 'yes' } | { 'concurrency.supersede': ['must be true or false'] }
        { live_statuses: %i[created], supersede: true } | { 'concurrency.supersede': ['needs a revision_resolver'] }
        { live_statuses: %i[created], feature_flag: '' } |
          { 'concurrency.feature_flag': ['must be the name of a feature flag'] }
        { live_statuses: %i[created], feature_flag: true } |
          { 'concurrency.feature_flag': ['must be the name of a feature flag'] }
      end

      with_them do
        it 'reports each problem on its key', :aggregate_failures do
          expect(record).to be_invalid
          expect(record.errors.messages).to eq(errors)
        end
      end
    end

    context 'with a revision resolver that takes the wrong keywords' do
      let(:concurrency) { { live_statuses: %i[created], revision_resolver: ->(project:) { project } } }

      it 'reports it on the revision_resolver key', :aggregate_failures do
        expect(record).to be_invalid
        expect(record.errors.messages).to eq(
          'concurrency.revision_resolver': ['must be nil, or a lambda or class accepting keyword arguments: resource']
        )
      end
    end
  end
end
