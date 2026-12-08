# frozen_string_literal: true

require 'fast_spec_helper'

RSpec.describe Gitlab::WorkItems::RelativeDateFilters, feature_category: :team_planning do
  let(:today) { Date.new(2020, 3, 15) }

  # At noon in Auckland it is still 14 March in UTC, so resolving in UTC would be a day off.
  around do |example|
    Time.use_zone('Pacific/Auckland') do
      travel_to(Time.zone.local(2020, 3, 15, 12)) { example.run }
    end
  end

  describe '.conflicting_key' do
    it 'returns the first key set as both a relative and an absolute filter' do
      relative_filters = { created_after: { amount: -1, unit: 'DAY' }, due_before: { amount: 1, unit: 'DAY' } }

      expect(described_class.conflicting_key(relative_filters, { due_before: today })).to eq(:due_before)
    end

    it 'returns nil when the relative and absolute filters use different keys' do
      relative_filters = { created_after: { amount: -1, unit: 'DAY' } }

      expect(described_class.conflicting_key(relative_filters, { due_before: today })).to be_nil
    end
  end

  describe '.apply!' do
    it 'replaces relative filters with absolute ones in the instance time zone', :aggregate_failures do
      params = {
        state: 'opened',
        created_after: Time.zone.now,
        relative_date_filters: {
          updated_before: { amount: -1, unit: 'WEEK' },
          due_after: { amount: 2, unit: 'MONTH' }
        }
      }

      result = described_class.apply!(params)

      expect(result).to be(params)
      expect(result).not_to have_key(:relative_date_filters)
      expect(result[:updated_before]).to eq(Time.zone.local(2020, 3, 8))
      expect(result[:updated_before].time_zone.name).to eq('Pacific/Auckland')
      expect(result[:due_after]).to eq(Date.new(2020, 5, 15))
      expect(result[:due_after]).to be_a(Date)
    end

    it 'leaves params without relative filters unchanged' do
      params = { state: 'opened' }

      expect(described_class.apply!(params)).to eq(state: 'opened')
    end

    it 'skips relative filters without a value' do
      params = { relative_date_filters: { created_after: nil, due_before: { amount: 1, unit: 'DAY' } } }

      expect(described_class.apply!(params)).to eq(due_before: Date.new(2020, 3, 16))
    end

    it 'raises ConflictError when a key is set both ways' do
      params = { created_after: Time.zone.now, relative_date_filters: { created_after: { amount: -1, unit: 'DAY' } } }

      expect { described_class.apply!(params) }
        .to raise_error(described_class::ConflictError) { |error| expect(error.key).to eq(:created_after) }
    end

    it 'raises OutOfRangeError when the date is out of range' do
      params = { relative_date_filters: { created_after: { amount: -9999, unit: 'YEAR' } } }

      expect { described_class.apply!(params) }.to raise_error(Gitlab::RelativeDate::OutOfRangeError)
    end
  end
end
