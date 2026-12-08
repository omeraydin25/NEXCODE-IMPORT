# frozen_string_literal: true

module SecretsManagement
  module CiVariablesMigration
    # Scans a project's CI/CD variables with the Secret Detection scanner in Sidekiq, and keeps
    # the rules each variable matched in the Rails cache while the result is being read.
    class VariableScanService
      include ReactiveCaching
      include Gitlab::Loggable

      FINISHED = 'finished'
      FAILED = 'failed'
      # Change it when the cached data changes shape, so a rolling deploy never reads the other shape.
      CACHE_VERSION = 2
      SCAN_TIME_LIMIT = 90.seconds

      self.reactive_cache_key = ->(service) { [service.class.name, CACHE_VERSION, service.id] }
      self.reactive_cache_work_type = :no_dependency_low_urgency
      self.reactive_cache_lifetime = 1.hour
      self.reactive_cache_refresh_interval = 10.minutes
      self.reactive_cache_hard_limit = 1.megabyte
      # Outlasts the scan, so a second scan can't take the lock while the first still runs.
      self.reactive_cache_lease_timeout = SCAN_TIME_LIMIT + 30.seconds
      self.reactive_cache_worker_finder = ->(id, *_args) { from_cache(id) }

      # The rules each variable matched, from one scan.
      class Result
        attr_reader :status, :scanned_at, :referencing_ids

        # @param status [String] FINISHED or FAILED
        # @param scanned_at [Time]
        # @param rules [Hash{String => Hash}] title and variable IDs for each rule ID that matched
        # @param referencing_ids [Array<Integer>] IDs of the matched variables whose value refers to other variables
        def initialize(status:, scanned_at:, rules:, referencing_ids: [])
          @status = status
          @scanned_at = scanned_at
          @rules = rules
          @referencing_ids = referencing_ids
        end

        # @return [Boolean]
        def finished?
          status == FINISHED
        end

        # @return [Array<Integer>] IDs of the variables a rule matched
        def matched_ids
          matches_by_variable_id.keys
        end

        # @param variable [Ci::Variable]
        # @return [Array<CiVariableScanner::Finding>] the rules the variable's value matched
        def rule_matches_for(variable)
          matches_by_variable_id.fetch(variable.id, [])
        end

        private

        attr_reader :rules

        # @return [Hash{Integer => Array<CiVariableScanner::Finding>}]
        def matches_by_variable_id
          @matches_by_variable_id ||= rules.each_with_object({}) do |(id, rule), index|
            match = CiVariableScanner::Finding.new(rule_id: id, title: rule['title'])
            rule['variable_ids'].each { |variable_id| (index[variable_id] ||= []) << match }
          end
        end
      end

      attr_reader :project

      # @param id [Integer] project ID
      # @return [VariableScanService, nil]
      def self.from_cache(id)
        project = Project.find_by_id(id)

        new(project) if project
      end

      # @param project [Project]
      def initialize(project)
        @project = project
      end

      # @return [Result, nil] nil until a scan has finished or failed
      def execute
        with_reactive_cache do |data|
          Result.new(status: data['status'], scanned_at: Time.zone.parse(data['scanned_at']), rules: data['rules'],
            referencing_ids: data['referencing_ids'])
        end
      end

      # @note Rule IDs map to the IDs of the variables they matched, a few bytes per match, which stays
      #   far below the cache limit at the plan's variable limit. Plain strings and integers read back
      #   the same from any cache coder. Returns nil, which reads as no result, when the flag or the
      #   secrets manager is off.
      # @return [Hash, nil] status, scan time, each matched rule's title and variable IDs, and the referencing IDs
      def calculate_reactive_cache
        return unless scannable?

        runtime_limiter = Gitlab::Metrics::RuntimeLimiter.new(SCAN_TIME_LIMIT)
        scanner = CiVariableScanner.new(runtime_limiter: runtime_limiter)
        rules = {}
        referencing_ids = []

        # No ORDER BY: ordering by id makes the planner walk ci_variables_pkey instead of a project_id index
        # for projects with many variables, and the query times out. So it plucks and slices, not each_batch.
        # rubocop:disable Database/AvoidUsingPluckWithoutLimit, CodeReuse/ActiveRecord -- one project's variables, limit 8,000 by default; sliced by BATCH_SIZE
        project.variables.pluck(:id).each_slice(CiVariableScanner::BATCH_SIZE) do |ids|
          # rubocop:enable Database/AvoidUsingPluckWithoutLimit, CodeReuse/ActiveRecord
          variables = project.variables.id_in(ids).to_a
          findings_by_id = scanner.scan(variables)
          findings_by_id.each do |variable_id, findings|
            findings.each do |finding|
              rule = rules[finding.rule_id] ||= { 'title' => finding.title, 'variable_ids' => [] }
              rule['variable_ids'] << variable_id
            end
          end
          referencing_ids.concat(referencing_ids_in(variables, findings_by_id))
        end

        matched_count = rules.values.flat_map { |rule| rule['variable_ids'] }.uniq.size
        log_scan(FINISHED, runtime_limiter, scanner, matched_count: matched_count)
        scan_data(FINISHED, rules, referencing_ids)
      rescue StandardError => e
        previous = Rails.cache.read(full_reactive_cache_key)
        # Only a change to failed is reported. A result that expired unread or was cleared reports again.
        Gitlab::ErrorTracking.track_exception(e, project_id: project.id) unless previous&.dig('status') == FAILED
        log_scan(FAILED, runtime_limiter, scanner, error: e)
        failed_data(previous)
      end

      # @note Required by ReactiveCaching, which finds the service again by it in the worker.
      # @return [Integer]
      def id
        project.id
      end

      private

      # @return [Boolean]
      def scannable?
        Feature.enabled?(:secrets_manager_ci_variables_migration_phase1, project) &&
          !!project.secrets_manager&.active?
      end

      # @param status [String] FINISHED or FAILED
      # @param rules [Hash{String => Hash}]
      # @param referencing_ids [Array<Integer>]
      # @return [Hash]
      def scan_data(status, rules, referencing_ids)
        {
          'status' => status, 'scanned_at' => Time.current.iso8601, 'rules' => rules,
          'referencing_ids' => referencing_ids
        }
      end

      # @note A raw value isn't expanded in a job, so a reference in it stays text and the secret gets the
      #   same value. The scanner has already decrypted each value it matched.
      # @param variables [Array<Ci::Variable>]
      # @param findings_by_id [Hash{Integer => Array<CiVariableScanner::Finding>}]
      # @return [Array<Integer>] IDs of the matched variables whose value refers to other variables
      def referencing_ids_in(variables, findings_by_id)
        variables.filter_map do |variable|
          next unless findings_by_id.key?(variable.id)

          variable.id if !variable.raw? && ExpandVariables.possible_var_reference?(variable.value)
        end
      end

      # @note Keeps the rule matches and scan time of the last scan that finished, so a failed refresh
      #   doesn't hide them.
      # @param previous [Hash, nil] the result cached before this scan
      # @return [Hash]
      def failed_data(previous)
        return scan_data(FAILED, {}, []) unless previous

        previous.merge('status' => FAILED)
      end

      # @param status [String] FINISHED or FAILED
      # @param runtime_limiter [Gitlab::Metrics::RuntimeLimiter, nil] nil when the scan failed before it started
      # @param scanner [CiVariableScanner, nil]
      # @param matched_count [Integer] variables a rule matched
      # @param error [StandardError, nil]
      def log_scan(status, runtime_limiter, scanner, matched_count: 0, error: nil)
        Gitlab::AppJsonLogger.info(build_structured_payload_labkit(
          message: 'CI/CD variable secret detection scan',
          Labkit::Fields::GL_PROJECT_ID => project.id,
          scan_status: status,
          variables_count: scanner&.variables_count.to_i,
          matched_count: matched_count,
          unscanned_count: scanner&.unscanned_count.to_i,
          deadline_hit: error.is_a?(CiVariableScanner::DeadlineExceeded),
          Labkit::Fields::ERROR_TYPE => error&.class&.name,
          scan_duration_s: runtime_limiter ? runtime_limiter.elapsed_time.round(6) : 0.0
        ))
      end
    end
  end
end
