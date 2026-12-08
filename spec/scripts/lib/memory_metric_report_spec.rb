# frozen_string_literal: true

require 'fast_spec_helper'
require_relative '../../../scripts/lib/memory_metric_report'

RSpec.describe MemoryMetricReport, feature_category: :tooling do
  subject(:report) do
    described_class.new(
      metric_name: 'test_memory_mb',
      title: 'Test memory',
      runs: runs,
      warn_threshold_mb: 25.0,
      increase_message: "This is %<change>s MiB more than on %<default_branch>s.\n",
      decrease_message: "This is %<change>s MiB less than on %<default_branch>s.\n",
      extra_rows: extra_rows,
      default_branch: 'master'
    )
  end

  let(:runs) { [1443.2, 1440.04, 1446.0, 1441.5, 1444.8] }
  let(:extra_rows) { [] }
  let(:ref_name) { 'feature-branch' }

  before do
    stub_const('ENV', ENV.to_h.merge('CI_COMMIT_REF_NAME' => ref_name))
  end

  describe '.median' do
    it 'returns the middle value for an odd number of values' do
      expect(described_class.median([3.0, 1.0, 2.0])).to eq(2.0)
    end

    it 'returns the mean of the middle values for an even number of values' do
      expect(described_class.median([4.0, 1.0, 2.0, 3.0])).to eq(2.5)
    end

    it 'rounds to one decimal place' do
      expect(described_class.median([1.04, 1.07])).to eq(1.1)
    end
  end

  describe '#initialize' do
    context 'without any runs' do
      let(:runs) { [] }

      it 'raises an error' do
        expect { report }.to raise_error(ArgumentError, 'runs must not be empty')
      end
    end
  end

  describe '#metrics' do
    it 'returns the median as an OpenMetrics gauge' do
      expect(report.metrics).to eq(<<~METRICS)
        # TYPE test_memory_mb gauge
        # UNIT test_memory_mb mebibytes
        test_memory_mb 1443.2
      METRICS
    end
  end

  describe 'comparing with the default branch' do
    using RSpec::Parameterized::TableSyntax

    where(:baseline, :change, :warns, :exit_code) do
      nil    | nil   | false | 0
      1443.2 | 0.0   | false | 0
      1418.2 | 25.0  | false | 0
      1418.1 | 25.1  | true  | 202
      1500.0 | -56.8 | false | 0
    end

    with_them do
      before do
        report.baseline = baseline
      end

      it 'calculates the change and whether to warn' do
        expect(report.change).to eq(change)
        expect(report.warn?).to eq(warns)
        expect(report.exit_code).to eq(exit_code)
      end
    end
  end

  describe '#summary' do
    let(:extra_rows) { [['Extra detail', 'something']] }

    context 'with a notable increase' do
      before do
        report.baseline = 1400.0
      end

      it 'shows the result, the default branch value and the change, with a warning' do
        expect(report.summary).to eq(<<~SUMMARY)
          Test memory (test_memory_mb)

            This pipeline: 1443.2 MiB (runs: 1443.2, 1440.0, 1446.0, 1441.5, 1444.8)
            Extra detail:  something
            master:        1400.0 MiB
            Change:        +43.2 MiB (notable above +/-25.0 MiB)

          WARNING: This is 43.2 MiB more than on master.
          For more information, see #{described_class::DOCS_URL}.
        SUMMARY
      end
    end

    context 'with a notable decrease' do
      before do
        report.baseline = 1500.0
      end

      it 'explains the drop without a warning' do
        expect(report.summary).to end_with("Change:        -56.8 MiB (notable above +/-25.0 MiB)\n\n" \
          "This is 56.8 MiB less than on master.\n")
      end
    end

    context 'without a notable change' do
      before do
        report.baseline = 1440.0
      end

      it 'says there is no notable change' do
        expect(report.summary).to end_with("No notable change from master.\n")
      end
    end

    context 'without a baseline' do
      it 'only shows the result' do
        expect(report.summary).to eq(<<~SUMMARY)
          Test memory (test_memory_mb)

            This pipeline: 1443.2 MiB (runs: 1443.2, 1440.0, 1446.0, 1441.5, 1444.8)
            Extra detail:  something

          No master result to compare with.
        SUMMARY
      end

      context 'when running on the default branch' do
        let(:ref_name) { 'master' }

        it 'says there is nothing to compare with' do
          expect(report.summary).to end_with("Running on master, so there's nothing to compare with.\n")
        end
      end
    end
  end
end
