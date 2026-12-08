# frozen_string_literal: true

module Security
  module ScanProfiles
    # Elasticsearch counts new vulnerabilities across the whole scope. Without it, Postgres estimates them from the
    # historical statistics and analyzers of a project sample scaled to the scope, so the queries stay small.
    class CreditEstimateService
      include Gitlab::Utils::StrongMemoize

      ACTIVITY_WINDOW_DAYS = 30
      SAST_RESOLUTION_RATIO = 0.1
      VULN_CONTEXT_RUN_DAYS_PER_MONTH = 20
      MAX_CANDIDATE_PROJECTS = 1_000
      SAMPLED_PROJECTS_COUNT = 200
      SNAPSHOT_DAYS_AGO = [42, 21].freeze

      # We don't have counts by report type, so new vulnerabilities are split among the analyzers a project runs.
      REPORT_TYPE_WEIGHTS = { sast: 19, secret_detection: 1, dependency_scanning: 56, container_scanning: 24 }.freeze
      ANALYZER_REPORT_TYPES = {
        sast: :sast, secret_detection_pipeline_based: :secret_detection,
        dependency_scanning: :dependency_scanning, container_scanning_pipeline_based: :container_scanning
      }.freeze
      CREDITS_PER_RUN = ::Vulnerabilities::AiTriage::CreditCosts::CREDITS_PER_RUN

      # @note `triggers` maps a trigger type to `{ run_mode:, severity_level: }` with defaults applied. A nil
      #   `project_ids` means all unarchived projects of the group.
      def initialize(group:, current_user:, triggers:, project_ids: nil)
        @group = group
        @current_user = current_user
        @triggers = triggers
        @project_ids = project_ids
      end

      def execute
        ServiceResponse.success(payload: {
          triggers: triggers.keys.map { |trigger_type| trigger_estimate(trigger_type) },
          window_days: ACTIVITY_WINDOW_DAYS,
          sampled: sampled?
        })
      end

      private

      attr_reader :group, :current_user, :triggers, :project_ids

      def trigger_estimate(trigger_type)
        credits_per_run = CREDITS_PER_RUN[trigger_type]
        # Rounds off float error, so a whole number of runs isn't rounded up.
        runs = monthly_runs(trigger_type).round(6).ceil if credits_per_run

        { trigger_type: trigger_type.to_s, runs: runs, credits: runs && (runs * credits_per_run) }
      end

      def monthly_runs(trigger_type)
        return 0 unless auto?(trigger_type) && projects_in_scope?

        # False positive detection also runs on tracked non-default branches.
        case trigger_type
        when :sast_false_positive then new_vulnerabilities(:sast, threshold_for(trigger_type), all_refs: true)
        when :secret_detection_false_positive
          new_vulnerabilities(:secret_detection, threshold_for(trigger_type), all_refs: true)
        when :sast_vulnerability_resolution then resolution_runs
        when :vulnerability_enrichment then active_projects * VULN_CONTEXT_RUN_DAYS_PER_MONTH
        else 0
        end
      end

      def resolution_runs
        # Manual false positive runs can also start resolution, but their volume can't be predicted.
        return 0 unless auto?(:sast_false_positive)

        # Resolution is started by the false positive flow, so a finding has to pass both thresholds.
        threshold = [threshold_for(:sast_false_positive), threshold_for(:sast_vulnerability_resolution)].max

        new_vulnerabilities(:sast, threshold) * SAST_RESOLUTION_RATIO
      end

      # @note An empty project filter would count the whole group.
      def projects_in_scope?
        project_ids.nil? || project_ids.any?
      end

      # @note Ignores custom CWE classes, so the count is an upper bound when they are set.
      def new_vulnerabilities(report_type, threshold, all_refs: false)
        count = severity_counts(report_type, all_refs).sum do |severity, value|
          severity_levels.fetch(severity, 0) >= threshold ? value : 0
        end

        elasticsearch? ? count : count * sample_scale
      end

      def severity_counts(report_type, all_refs)
        strong_memoize_with(:severity_counts, report_type, all_refs) do
          elasticsearch? ? severity_counts_from_es(report_type, all_refs) : severity_counts_from_pg(report_type)
        end
      end

      def severity_counts_from_es(report_type, all_refs)
        params = { report_type: [report_type.to_s], created_after: window_start, created_before: window_end }
        params[:tracked_refs_scope] = :all_refs if all_refs
        # Elasticsearch scopes the projects to the group and leaves out archived ones.
        params[:project_id] = project_ids unless project_ids.nil?

        ::Search::AdvancedFinders::Security::Vulnerability::CountBySeverityFinder.new(group, params).execute
          .transform_values { |value| value['count'] }
      end

      # @note Statistics only cover the default branch, so tracked branches are left out.
      def severity_counts_from_pg(report_type)
        window_ratio = ACTIVITY_WINDOW_DAYS.fdiv(SNAPSHOT_DAYS_AGO.max)

        arrivals_by_project.each_with_object(Hash.new(0)) do |(project_id, arrivals), counts|
          share = report_type_share(project_id, report_type)
          next if share == 0

          arrivals.each { |severity, count| counts[severity] += count * share * window_ratio }
        end
      end

      def current_statistics
        ::Vulnerabilities::Statistic.by_projects(sampled_project_ids).index_by(&:project_id)
      end
      strong_memoize_attr :current_statistics

      def snapshots
        trend_dates.map do |date|
          ::Vulnerabilities::HistoricalStatistic.latest_on(date, current_statistics.keys).index_by(&:project_id)
        end
      end
      strong_memoize_attr :snapshots

      def arrivals_by_project
        current_statistics.transform_values { |statistic| arrivals(statistic) }
          .reject { |_, counts| counts.values.all?(&:zero?) }
      end
      strong_memoize_attr :arrivals_by_project

      # @note A missing snapshot means the project had no open vulnerabilities yet.
      def arrivals(statistic)
        history = [*snapshots.map { |by_project| by_project.fetch(statistic.project_id, nil) }, statistic]

        severity_levels.each_key.to_h do |severity|
          counts = history.map { |row| row&.read_attribute(severity).to_i }

          [severity.to_s, counts.each_cons(2).sum { |older, newer| [newer - older, 0].max }]
        end
      end

      def report_type_share(project_id, report_type)
        report_types = analyzed_report_types.fetch(project_id, [])
        return 0 unless report_types.include?(report_type)

        REPORT_TYPE_WEIGHTS[report_type].fdiv(report_types.sum { |type| REPORT_TYPE_WEIGHTS[type] })
      end

      def analyzed_report_types
        ::Security::AnalyzerProjectStatus.configured_types(arrivals_by_project.keys, ANALYZER_REPORT_TYPES.keys)
          .group_by(&:first)
          .transform_values { |rows| rows.map { |_, type| ANALYZER_REPORT_TYPES[type.to_sym] }.uniq }
      end
      strong_memoize_attr :analyzed_report_types

      def trend_dates
        SNAPSHOT_DAYS_AGO.sort.reverse.map { |days| days.days.ago.to_date }
      end
      strong_memoize_attr :trend_dates

      def active_projects
        recent_project_ids = ::Project.id_in(sampled_project_ids).with_repository_updated_since(window_start)
          .pluck_primary_key

        count = ::Vulnerabilities::Statistic.by_projects(recent_project_ids)
          .with_severity_at_or_above(severity_levels.key(threshold_for(:vulnerability_enrichment)))
          .count

        count * sample_scale
      end

      # @note Sorted, so the spread only changes when the projects in scope do.
      def scope_project_ids
        ids = project_ids.nil? ? group.all_unarchived_project_ids.pluck_primary_key : project_ids.uniq

        ids.sort
      end
      strong_memoize_attr :scope_project_ids

      def candidate_project_ids
        step = [total_project_count.fdiv(MAX_CANDIDATE_PROJECTS).ceil, 1].max

        scope_project_ids.each_slice(step).map(&:first)
      end
      strong_memoize_attr :candidate_project_ids

      # @note Given IDs are checked against the group only after sampling, so the check stays small.
      def sampled_projects
        ::Project.id_in(project_sample).non_archived.by_any_overlap_with_traversal_ids(group.id)
      end

      # @note Statistics are on another database, so the checked IDs are loaded first.
      def sampled_project_ids
        project_ids.nil? ? project_sample : sampled_projects.pluck_primary_key
      end
      strong_memoize_attr :sampled_project_ids

      # @note Seeded by the date, so reloading the page gives the same estimate within the same day.
      def project_sample
        candidate_project_ids.sample(SAMPLED_PROJECTS_COUNT, random: Random.new(Date.current.jd))
      end
      strong_memoize_attr :project_sample

      def total_project_count
        scope_project_ids.size
      end
      strong_memoize_attr :total_project_count

      def sampled?
        # Elasticsearch counts every project, so only vulnerability context is sampled there.
        sampled_trigger_types = elasticsearch? ? [:vulnerability_enrichment] : CREDITS_PER_RUN.keys

        sampled_trigger_types.any? { |trigger_type| auto?(trigger_type) } && more_projects_than_sampled?
      end

      def more_projects_than_sampled?
        total_project_count > SAMPLED_PROJECTS_COUNT
      end

      def sample_scale
        more_projects_than_sampled? ? total_project_count.fdiv(SAMPLED_PROJECTS_COUNT) : 1
      end

      def elasticsearch?
        Ability.allowed?(current_user, :access_advanced_vulnerability_management, group)
      end
      strong_memoize_attr :elasticsearch?

      def auto?(trigger_type)
        triggers.dig(trigger_type, :run_mode).to_s == 'auto'
      end

      def threshold_for(trigger_type)
        severity_levels.fetch(triggers.dig(trigger_type, :severity_level))
      end

      def severity_levels
        ::Enums::Vulnerability.severity_levels
      end

      def window_start
        (ACTIVITY_WINDOW_DAYS - 1).days.ago.beginning_of_day
      end
      strong_memoize_attr :window_start

      def window_end
        Time.current.end_of_day
      end
      strong_memoize_attr :window_end
    end
  end
end
