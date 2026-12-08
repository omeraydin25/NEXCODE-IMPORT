# frozen_string_literal: true

module Security
  module DependencyFirewall
    # Evaluates packages a job restored from the CI cache, which never pass through the job proxy.
    # Always evaluates against current policies and package data; no verdict reuse.
    class EvaluateCachedPackagesService
      include ::Gitlab::Loggable
      include ::Gitlab::Utils::StrongMemoize

      MAX_PACKAGES = 1_000
      MAX_FIELD_LENGTH = 255
      OUTCOME_PRECEDENCE = %i[blocked warned allowed].freeze

      def initialize(project:, current_user:, packages:, session_id: nil)
        @project = project
        @current_user = current_user
        @packages = packages
        @session_id = session_id
      end

      def execute
        return error(:invalid_packages) unless valid_packages?
        return error(:not_enforced) unless Availability.enforced_for?(project)

        started_at = ::Gitlab::Metrics::System.monotonic_time

        results = evaluate_each
        # A partial verdict could hide a blocked package, so one failure fails the whole check.
        return error(:evaluation_failed) if results.nil?

        verdict = build_verdict(results)
        log_evaluation(verdict, ::Gitlab::Metrics::System.monotonic_time - started_at)

        ServiceResponse.success(payload: verdict)
      end

      private

      attr_reader :project, :current_user, :packages, :session_id

      def unique_packages
        packages.map { |pkg| pkg.to_h.symbolize_keys.slice(:ecosystem, :name, :version) }.uniq
      end
      strong_memoize_attr :unique_packages

      def valid_packages?
        return false if unique_packages.empty? || unique_packages.size > MAX_PACKAGES

        unique_packages.all? do |pkg|
          pkg[:name].present? && pkg[:version].present? &&
            pkg.values_at(:name, :version).all? { |value| value.to_s.length <= MAX_FIELD_LENGTH } &&
            EvaluatePackageService::ECOSYSTEMS.include?(pkg[:ecosystem].to_s)
        end
      end

      def evaluate_each
        unique_packages.each_with_object([]) do |pkg, results|
          result = EvaluatePackageService.new(
            project: project, current_user: current_user, operation: 'download', session_id: session_id, **pkg
          ).execute
          # break makes the whole call return nil, so the remaining packages are not queried
          break if result.error?

          results << [pkg, result]
        end
      end

      def build_verdict(results)
        findings = results.filter_map do |pkg, result|
          outcome = result.payload[:outcome]
          pkg.merge(outcome: outcome, reason: result.payload[:reason]) unless outcome == :allowed
        end

        {
          outcome: OUTCOME_PRECEDENCE.find { |outcome| findings.any? { |finding| finding[:outcome] == outcome } } ||
            :allowed,
          evaluated: unique_packages.size,
          findings: findings
        }
      end

      def log_evaluation(verdict, duration)
        ::Gitlab::AppJsonLogger.info(
          build_structured_payload_labkit(
            event: 'dependency_firewall_cache_evaluation',
            outcome: verdict[:outcome].to_s,
            packages: verdict[:evaluated],
            evaluation_duration_s: duration.round(6),
            ::Labkit::Fields::GL_PROJECT_ID => project.id
          )
        )
      end

      def error(reason)
        ServiceResponse.error(message: reason.to_s.humanize, reason: reason)
      end
    end
  end
end
