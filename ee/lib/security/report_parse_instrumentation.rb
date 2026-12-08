# frozen_string_literal: true

module Security
  # Records the size of a security report artifact and the time and memory spent
  # parsing it. Reports above CANDIDATE_LIMIT_BYTES are only counted, never
  # rejected: the data is input for the limit decision in
  # https://gitlab.com/gitlab-org/gitlab/-/issues/639843.
  class ReportParseInstrumentation
    include ::Gitlab::Loggable

    # Dry run only. The same limit Gitlab::Json::PARSE_LIMITS applies when
    # Security::ProcessScanEventsService reads these artifacts.
    CANDIDATE_LIMIT_BYTES = ::Gitlab::Json::PARSE_LIMITS[:max_json_size_bytes]

    # Smaller reports are only counted in the metrics, unless the parse failed.
    LOG_THRESHOLD_BYTES = 1.megabyte

    SIZE_BUCKETS = [1, 5, 10, 20, 50, 100, 250, 500, 1024].map(&:megabytes).freeze
    MEMORY_BUCKETS = [10, 50, 100, 250, 500, 1024, 2560, 5120, 10240].map(&:megabytes).freeze
    DURATION_BUCKETS = [0.1, 0.5, 1, 5, 10, 30, 60, 120, 300].freeze

    def self.instrument(artifact, &block)
      new(artifact).instrument(&block)
    end

    def initialize(artifact)
      @artifact = artifact
    end

    # @return [Array<Gitlab::Ci::Reports::Security::Report>] the result of the block
    def instrument
      return yield unless enabled?

      measurement = start_measurement
      reports = nil

      begin
        reports = yield
      ensure
        record(measurement, reports) if measurement
      end
    end

    private

    attr_reader :artifact

    def enabled?
      ::Feature.enabled?(:security_report_parse_instrumentation, artifact.project)
    end

    # @note Instrumentation must never fail the parse it measures, so both ends rescue.
    def start_measurement
      {
        allocations: ::Gitlab::Memory::Instrumentation.start_thread_memory_allocations,
        started_at: ::Gitlab::Metrics::System.monotonic_time
      }
    rescue StandardError => e
      track_error(e)
      nil
    end

    def record(measurement, reports)
      duration_s = ::Gitlab::Metrics::System.monotonic_time - measurement[:started_at]
      memory = ::Gitlab::Memory::Instrumentation.measure_thread_memory_allocations(measurement[:allocations])
      size = artifact.size.to_i
      exceeds_candidate_limit = size > CANDIDATE_LIMIT_BYTES
      errored = reports.nil? || reports.any?(&:errored?)
      labels = { file_type: artifact.file_type }

      observe_metrics(labels, size, duration_s, memory, exceeds_candidate_limit)
      return unless size >= LOG_THRESHOLD_BYTES || errored

      log(size, duration_s, memory, reports, exceeds_candidate_limit, errored)
    rescue StandardError => e
      track_error(e)
    end

    def track_error(error)
      ::Gitlab::ErrorTracking.track_and_raise_for_dev_exception(error, job_artifact_id: artifact.id)
    end

    def observe_metrics(labels, size, duration_s, memory, exceeds_candidate_limit)
      size_histogram.observe(labels, size)
      duration_histogram.observe(labels, duration_s)
      memory_histogram.observe(labels, memory[:mem_total_bytes]) if memory
      over_candidate_limit_counter.increment(labels) if exceeds_candidate_limit
    end

    def log(size, duration_s, memory, reports, exceeds_candidate_limit, errored)
      payload = build_structured_payload_labkit(
        Labkit::Fields::LOG_MESSAGE => 'Security report parsed',
        Labkit::Fields::GL_PROJECT_ID => artifact.project_id,
        Labkit::Fields::GL_PIPELINE_ID => artifact.job.pipeline_id,
        Labkit::Fields::DURATION_S => duration_s.round(3),
        job_id: artifact.job_id,
        job_artifact_id: artifact.id,
        file_type: artifact.file_type,
        artifact_size_bytes: size,
        candidate_limit_bytes: CANDIDATE_LIMIT_BYTES,
        exceeds_candidate_limit: exceeds_candidate_limit,
        reports_count: reports&.size,
        findings_count: reports&.sum { |report| report.findings.size },
        errored: errored
      )

      ::Gitlab::AppJsonLogger.info(payload.merge((memory || {}).stringify_keys))
    end

    def size_histogram
      ::Gitlab::Metrics.histogram(
        :gitlab_security_report_parse_size_bytes,
        'Size of security report artifacts that were parsed',
        {},
        SIZE_BUCKETS
      )
    end

    def duration_histogram
      ::Gitlab::Metrics.histogram(
        :gitlab_security_report_parse_duration_seconds,
        'Time spent reading and parsing a security report artifact',
        {},
        DURATION_BUCKETS
      )
    end

    def memory_histogram
      ::Gitlab::Metrics.histogram(
        :gitlab_security_report_parse_allocated_bytes,
        'Memory allocated by the thread while reading and parsing a security report artifact',
        {},
        MEMORY_BUCKETS
      )
    end

    def over_candidate_limit_counter
      ::Gitlab::Metrics.counter(
        :gitlab_security_report_parse_over_candidate_limit_total,
        'Parsed security report artifacts larger than the candidate byte limit (dry run, nothing rejected)'
      )
    end
  end
end
