# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::ReportParseInstrumentation, feature_category: :vulnerability_management do
  let_it_be(:job) { create(:ci_build) }
  let_it_be(:artifact) { create(:ee_ci_job_artifact, :sast, job: job) }

  let(:report) do
    instance_double(::Gitlab::Ci::Reports::Security::Report, findings: [:finding_1, :finding_2], errored?: false)
  end

  let(:reports) { [report] }
  let(:labels) { { file_type: 'sast' } }

  let(:size_histogram) { instance_double(::Prometheus::Client::Histogram, observe: nil) }
  let(:duration_histogram) { instance_double(::Prometheus::Client::Histogram, observe: nil) }
  let(:memory_histogram) { instance_double(::Prometheus::Client::Histogram, observe: nil) }
  let(:over_limit_counter) { instance_double(::Prometheus::Client::Counter, increment: nil) }

  subject(:instrument) { described_class.instrument(artifact) { reports } }

  before do
    allow(::Gitlab::Metrics).to receive(:histogram).and_call_original
    allow(::Gitlab::Metrics).to receive(:counter).and_call_original
    allow(::Gitlab::Metrics).to receive(:histogram)
      .with(:gitlab_security_report_parse_size_bytes, anything, {}, described_class::SIZE_BUCKETS)
      .and_return(size_histogram)
    allow(::Gitlab::Metrics).to receive(:histogram)
      .with(:gitlab_security_report_parse_duration_seconds, anything, {}, described_class::DURATION_BUCKETS)
      .and_return(duration_histogram)
    allow(::Gitlab::Metrics).to receive(:histogram)
      .with(:gitlab_security_report_parse_allocated_bytes, anything, {}, described_class::MEMORY_BUCKETS)
      .and_return(memory_histogram)
    allow(::Gitlab::Metrics).to receive(:counter)
      .with(:gitlab_security_report_parse_over_candidate_limit_total, anything)
      .and_return(over_limit_counter)

    allow(::Gitlab::AppJsonLogger).to receive(:info)
  end

  context 'when the feature flag is disabled' do
    before do
      stub_feature_flags(security_report_parse_instrumentation: false)
    end

    it 'returns the result of the block without recording anything', :aggregate_failures do
      expect(instrument).to eq(reports)

      expect(::Gitlab::AppJsonLogger).not_to have_received(:info)
      expect(size_histogram).not_to have_received(:observe)
      expect(duration_histogram).not_to have_received(:observe)
    end
  end

  context 'when the feature flag is enabled for another project' do
    let_it_be(:other_project) { create(:project) }

    before do
      stub_feature_flags(security_report_parse_instrumentation: other_project)
    end

    it 'does not record anything' do
      instrument

      expect(::Gitlab::AppJsonLogger).not_to have_received(:info)
    end
  end

  context 'when the feature flag is enabled for the project' do
    let(:size) { described_class::LOG_THRESHOLD_BYTES }

    before do
      stub_feature_flags(security_report_parse_instrumentation: artifact.project)
      allow(::Gitlab::Metrics::System).to receive(:monotonic_time).and_return(10.0, 12.5)
      allow(artifact).to receive(:size).and_return(size)
    end

    it 'returns the result of the block' do
      expect(instrument).to eq(reports)
    end

    it 'observes the size and duration histograms', :aggregate_failures do
      instrument

      expect(size_histogram).to have_received(:observe).with(labels, size)
      expect(duration_histogram).to have_received(:observe).with(labels, 2.5)
      expect(over_limit_counter).not_to have_received(:increment)
    end

    context 'when the artifact is at the log threshold' do
      it 'logs the artifact size, parse duration and parse result' do
        instrument

        expect(::Gitlab::AppJsonLogger).to have_received(:info).with(
          a_hash_including(
            'class_name' => described_class.name,
            'message' => 'Security report parsed',
            'gl_project_id' => artifact.project_id,
            'gl_pipeline_id' => job.pipeline_id,
            'duration_s' => 2.5,
            'job_id' => job.id,
            'job_artifact_id' => artifact.id,
            'file_type' => 'sast',
            'artifact_size_bytes' => size,
            'candidate_limit_bytes' => 20.megabytes,
            'exceeds_candidate_limit' => false,
            'reports_count' => 1,
            'findings_count' => 2,
            'errored' => false
          )
        )
      end
    end

    context 'when the artifact is below the log threshold' do
      let(:size) { described_class::LOG_THRESHOLD_BYTES - 1 }

      before do
        allow(::Gitlab::Memory::Instrumentation).to receive_messages(
          start_thread_memory_allocations: { total_allocated_objects: 0 },
          measure_thread_memory_allocations: { mem_objects: 1, mem_bytes: 2, mem_mallocs: 3, mem_total_bytes: 42 }
        )
      end

      it 'observes the metrics without logging', :aggregate_failures do
        instrument

        expect(size_histogram).to have_received(:observe).with(labels, size)
        expect(duration_histogram).to have_received(:observe).with(labels, 2.5)
        expect(memory_histogram).to have_received(:observe).with(labels, 42)
        expect(::Gitlab::AppJsonLogger).not_to have_received(:info)
      end

      context 'when a parsed report is errored' do
        let(:report) do
          instance_double(::Gitlab::Ci::Reports::Security::Report, findings: [], errored?: true)
        end

        it 'logs the report as errored' do
          instrument

          expect(::Gitlab::AppJsonLogger).to have_received(:info)
            .with(a_hash_including('artifact_size_bytes' => size, 'errored' => true, 'findings_count' => 0))
        end
      end

      context 'when the block raises' do
        subject(:instrument) { described_class.instrument(artifact) { raise ArgumentError, 'boom' } }

        it 're-raises the error and logs the parse', :aggregate_failures do
          expect { instrument }.to raise_error(ArgumentError, 'boom')

          expect(::Gitlab::AppJsonLogger).to have_received(:info)
            .with(a_hash_including('errored' => true, 'reports_count' => nil, 'findings_count' => nil))
          expect(size_histogram).to have_received(:observe).with(labels, size)
        end
      end
    end

    context 'when thread memory allocation tracking is available' do
      let(:memory) { { mem_objects: 10, mem_bytes: 200, mem_mallocs: 3, mem_total_bytes: 600 } }

      before do
        allow(::Gitlab::Memory::Instrumentation).to receive_messages(
          start_thread_memory_allocations: { total_allocated_objects: 0 },
          measure_thread_memory_allocations: memory
        )
      end

      it 'logs the allocation delta and observes the memory histogram', :aggregate_failures do
        instrument

        expect(::Gitlab::AppJsonLogger).to have_received(:info).with(
          a_hash_including('mem_objects' => 10, 'mem_bytes' => 200, 'mem_mallocs' => 3, 'mem_total_bytes' => 600)
        )
        expect(memory_histogram).to have_received(:observe).with(labels, 600)
      end
    end

    context 'when thread memory allocation tracking is not available' do
      before do
        allow(::Gitlab::Memory::Instrumentation).to receive(:measure_thread_memory_allocations).and_return(nil)
      end

      it 'does not log allocation fields or observe the memory histogram', :aggregate_failures do
        instrument

        expect(::Gitlab::AppJsonLogger).to have_received(:info).with(hash_not_including('mem_total_bytes'))
        expect(memory_histogram).not_to have_received(:observe)
      end
    end

    context 'when the artifact is larger than the candidate limit' do
      let(:size) { described_class::CANDIDATE_LIMIT_BYTES + 1 }

      it 'still returns the parsed reports' do
        expect(instrument).to eq(reports)
      end

      it 'counts and logs the artifact as over the candidate limit', :aggregate_failures do
        instrument

        expect(over_limit_counter).to have_received(:increment).with(labels)
        expect(::Gitlab::AppJsonLogger).to have_received(:info).with(
          a_hash_including('artifact_size_bytes' => size, 'exceeds_candidate_limit' => true)
        )
      end
    end

    context 'when the artifact is exactly at the candidate limit' do
      let(:size) { described_class::CANDIDATE_LIMIT_BYTES }

      it 'does not count it as over the limit' do
        instrument

        expect(over_limit_counter).not_to have_received(:increment)
      end
    end

    context 'when recording fails' do
      let(:error) { StandardError.new('logger down') }

      before do
        allow(::Gitlab::AppJsonLogger).to receive(:info).and_raise(error)
        allow(::Gitlab::ErrorTracking).to receive(:track_and_raise_for_dev_exception)
      end

      it 'tracks the error and returns the result of the block', :aggregate_failures do
        expect(instrument).to eq(reports)

        expect(::Gitlab::ErrorTracking).to have_received(:track_and_raise_for_dev_exception)
          .with(error, job_artifact_id: artifact.id)
      end
    end

    context 'when starting the measurement fails' do
      let(:error) { StandardError.new('no allocation counters') }

      before do
        allow(::Gitlab::Memory::Instrumentation).to receive(:start_thread_memory_allocations).and_raise(error)
        allow(::Gitlab::ErrorTracking).to receive(:track_and_raise_for_dev_exception)
      end

      it 'tracks the error and returns the result of the block without recording', :aggregate_failures do
        expect(instrument).to eq(reports)

        expect(::Gitlab::ErrorTracking).to have_received(:track_and_raise_for_dev_exception)
          .with(error, job_artifact_id: artifact.id)
        expect(size_histogram).not_to have_received(:observe)
        expect(::Gitlab::AppJsonLogger).not_to have_received(:info)
      end
    end

    context 'when measuring the allocations fails after the block raised' do
      let(:error) { StandardError.new('no allocation counters') }

      subject(:instrument) { described_class.instrument(artifact) { raise ArgumentError, 'boom' } }

      before do
        allow(::Gitlab::Memory::Instrumentation).to receive(:measure_thread_memory_allocations).and_raise(error)
        allow(::Gitlab::ErrorTracking).to receive(:track_and_raise_for_dev_exception)
      end

      it 're-raises the error of the block and tracks the measurement error', :aggregate_failures do
        expect { instrument }.to raise_error(ArgumentError, 'boom')

        expect(::Gitlab::ErrorTracking).to have_received(:track_and_raise_for_dev_exception)
          .with(error, job_artifact_id: artifact.id)
      end
    end
  end
end
