# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Metrics::GroupActivitySlis, feature_category: :value_stream_management do
  let(:counter) { instance_double(Prometheus::Client::Counter, increment: nil) }

  before do
    allow(Gitlab::Metrics).to receive(:counter)
      .with(:gitlab_group_activity_count_too_large_total, anything)
      .and_return(counter)
  end

  describe '.initialize_slis!' do
    it 'creates a series at zero for every count type and source', :aggregate_failures do
      described_class.initialize_slis!

      %w[issues merge_requests new_members].product(%w[timeout cache]).each do |count_type, source|
        expect(counter).to have_received(:increment).with({ count_type: count_type, source: source }, 0)
      end

      expect(counter).to have_received(:increment).exactly(6).times
    end
  end

  describe '.increment_too_large' do
    it 'increments the series for the count type and source' do
      described_class.increment_too_large(count_type: :issues, source: 'timeout')

      expect(counter).to have_received(:increment).with({ count_type: 'issues', source: 'timeout' }, 1)
    end

    it 'accepts a Symbol source like a Symbol count type' do
      described_class.increment_too_large(count_type: :issues, source: :timeout)

      expect(counter).to have_received(:increment).with({ count_type: 'issues', source: 'timeout' }, 1)
    end

    it 'raises in development and test for a count type without a zero series' do
      expect { described_class.increment_too_large(count_type: :epics, source: 'timeout') }
        .to raise_error(ArgumentError, /without a zero series/)
    end

    it 'raises in development and test for a source without a zero series' do
      expect { described_class.increment_too_large(count_type: :issues, source: 'unknown') }
        .to raise_error(ArgumentError, /without a zero series/)
    end

    it 'still increments when the error is only logged' do
      allow(Gitlab::ErrorTracking).to receive(:track_and_raise_for_dev_exception)

      described_class.increment_too_large(count_type: :epics, source: 'timeout')

      expect(counter).to have_received(:increment).with({ count_type: 'epics', source: 'timeout' }, 1)
    end
  end

  it 'only lists count types the calculator supports' do
    calculator = Analytics::GroupActivityCalculator.new(build_stubbed(:group), build_stubbed(:user))

    described_class::COUNT_TYPES.each do |count_type|
      allow(calculator).to receive(:"#{count_type}_count")

      expect { calculator.too_large?(count_type.to_sym) }.not_to raise_error
    end
  end

  it 'is enabled only in Puma', :aggregate_failures do
    registered = Gitlab::Metrics::SliConfig.registered_classes.select { |c| c.klass == described_class }

    allow(Gitlab::Runtime).to receive_messages(puma?: true, sidekiq?: false)
    expect(registered.filter_map(&:enabled_class)).to eq([described_class])

    allow(Gitlab::Runtime).to receive_messages(puma?: false, sidekiq?: true)
    expect(registered.filter_map(&:enabled_class)).to be_empty
  end
end
