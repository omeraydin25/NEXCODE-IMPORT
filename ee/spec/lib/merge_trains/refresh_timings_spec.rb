# frozen_string_literal: true

require 'fast_spec_helper'

RSpec.describe MergeTrains::RefreshTimings, feature_category: :merge_trains do
  subject(:timings) { described_class.new }

  let(:clock) { [100.0] }

  before do
    allow(::Gitlab::Metrics::System).to receive(:monotonic_time) { clock.first }
  end

  describe '#instrument' do
    it 'returns the block value' do
      expect(timings.instrument(:validation) { :done }).to eq(:done)
    end

    it 'adds up the time spent in each phase' do
      timings.instrument(:merge) { clock[0] += 1.25 }
      timings.instrument(:merge) { clock[0] += 0.5 }
      timings.instrument(:train_ref) { clock[0] += 0.25 }

      expect(timings.to_h).to eq(
        validation_duration_s: 0.0,
        train_ref_duration_s: 0.25,
        pipeline_creation_duration_s: 0.0,
        merge_duration_s: 1.75
      )
    end

    it 'records the time when the block raises' do
      expect do
        timings.instrument(:train_ref) do
          clock[0] += 2.0
          raise ArgumentError, 'deadline'
        end
      end.to raise_error(ArgumentError, 'deadline')

      expect(timings.to_h).to include(train_ref_duration_s: 2.0)
    end

    it 'rejects an unknown phase' do
      expect { timings.instrument(:unknown) { nil } }.to raise_error(ArgumentError, 'unknown phase: unknown')
    end
  end

  describe '#observe_merge_wait' do
    it 'keeps the longest wait' do
      timings.observe_merge_wait(4.0)
      timings.observe_merge_wait(12.5)
      timings.observe_merge_wait(1.0)

      expect(timings.to_h).to include(max_merge_wait_duration_s: 12.5)
    end
  end

  describe '#to_h' do
    it 'rounds the totals' do
      timings.instrument(:validation) { clock[0] += 0.1234567 }
      timings.observe_merge_wait(2.1234567)

      expect(timings.to_h).to include(validation_duration_s: 0.123457, max_merge_wait_duration_s: 2.123457)
    end

    it 'leaves out the merge wait when no car started merging' do
      expect(timings.to_h).not_to have_key(:max_merge_wait_duration_s)
    end
  end
end
