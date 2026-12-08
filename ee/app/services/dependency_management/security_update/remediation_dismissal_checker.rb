# frozen_string_literal: true

module DependencyManagement
  module SecurityUpdate
    # Decides whether a proposed remediation should be skipped because a user already closed an MR for it.
    # With dependency_management_exact_version_dismissals on, only the exact version that was closed is
    # skipped, and #earlier_dismissal names a close at another version. With it off, any version up to the
    # highest closed one is skipped.
    class RemediationDismissalChecker
      include Gitlab::Utils::StrongMemoize

      # merge_request_reference gets no Markdown escaping, so fill it from Rails records only.
      Dismissal = Struct.new(:name, :version, :closed_at, :merge_request_reference, :source, keyword_init: true)
      Reproposal = Struct.new(:dismissal, :proposed_version, :highest_dismissed_version, :direction,
        keyword_init: true)

      # @param project [Project]
      # @param vulnerability [Vulnerability] the vulnerability being remediated
      # @param sbom_occurrence [Sbom::Occurrence, nil] the occurrence the branch was built
      #   from. Must match what the writer recorded, or the row is never found. Nil when
      #   it cannot be resolved, and then no row is read.
      def initialize(project:, vulnerability:, sbom_occurrence:)
        @project = project
        @vulnerability = vulnerability
        @sbom_occurrence = sbom_occurrence
      end

      # @param output [OutputParser::Result] the orchestrator output for the current attempt
      # @return [Boolean]
      # @note With dependency_management_exact_version_dismissals on, only a dismissal at the proposed version
      #   of the remediated dependency blocks: a package bumped alongside it never decides. Without an
      #   occurrence there is no name to judge, so that case keeps the title rule, as does the flag off, and
      #   so does an output without the remediated dependency, for example when the updater bumps a parent.
      def dismissed?(output)
        return dismissed_by_record?(output) || dismissed_by_merge_request_history?(output) unless exact_version_rule?

        candidate = proposed_version(output)
        return dismissed_by_merge_request_history?(output) unless candidate

        closed_version?(candidate)
      end

      # @param output [OutputParser::Result]
      # @param merge_request [MergeRequest] the open merge request the refresh would update
      # @return [Boolean] true when a refresh would move the open merge request onto a closed version
      # @note Only the exact-version rule can leave an open merge request below a closed version. A refresh
      #   that keeps the merge request at its own version, or leaves out the remediated dependency, goes ahead.
      def refresh_dismissed?(output, merge_request)
        return false unless exact_version_rule?

        candidate = proposed_version(output)
        return false unless candidate

        current = current_version(merge_request)
        return false if current && same_version?(candidate, current)

        closed_version?(candidate)
      end

      # @param output [OutputParser::Result] the orchestrator output for the current attempt
      # @return [Dismissal, nil] the dismissal at another version closed last, or nil when there is
      #   none to name or the flag is off
      # @note A dismissal with no close date or merge request is skipped, since the sentence needs both.
      def earlier_dismissal(output)
        return unless exact_version_rule?

        strong_memoize_with(:earlier_dismissal, output) do
          candidate = proposed_version(output)
          next unless candidate

          dismissals
            .select { |dismissal| dismissal.closed_at && dismissal.merge_request_reference }
            .reject { |dismissal| same_version?(candidate, dismissal.version) }
            .max_by(&:closed_at)
        end
      end

      # @param output [OutputParser::Result]
      # @return [Reproposal, nil] the re-proposal of a version a maintainer did not close, or nil when
      #   {#earlier_dismissal} names none
      # @note The direction is against the highest closed version, so 'lower' counts exactly the
      #   proposals the old at-or-below rule would have blocked.
      def reproposal(output)
        dismissal = earlier_dismissal(output)
        return unless dismissal

        candidate = proposed_version(output)
        highest = dismissals.map(&:version).reject { |version| same_version?(candidate, version) }
          .reduce { |max, version| higher_version?(version, max) ? version : max }

        Reproposal.new(
          dismissal: dismissal,
          proposed_version: candidate,
          highest_dismissed_version: highest,
          direction: higher_version?(candidate, highest) ? 'higher' : 'lower'
        )
      end

      private

      attr_reader :project, :vulnerability, :sbom_occurrence

      # @return [Boolean]
      def exact_version_rule?
        sbom_occurrence.present? && Feature.enabled?(:dependency_management_exact_version_dismissals, project)
      end
      strong_memoize_attr :exact_version_rule?

      # @param candidate [String]
      # @param dismissed_version [String]
      # @return [Boolean]
      # @note The same rule the remediation row applies, so the row and this check agree on what was closed.
      def same_version?(candidate, dismissed_version)
        purl_type = sbom_occurrence.purl_type

        ::DependencyManagement::Remediation.same_version?(candidate, dismissed_version, purl_type) do |reason|
          log_uncomparable(candidate, dismissed_version, reason)
        end
      end

      # @param candidate [String]
      # @param other [String]
      # @return [Boolean]
      def higher_version?(candidate, other)
        ::DependencyManagement::Remediation.higher_version?(candidate, other, sbom_occurrence.purl_type) do |reason|
          log_uncomparable(candidate, other, reason)
        end
      end

      # @param version [String]
      # @param other [String]
      # @param reason [String]
      # @return [void]
      # @note Once per pair, as one run compares the same pair on several paths. The keys name no role,
      #   because a pair can be a proposal, a dismissal, the installed version or the open MR's version.
      def log_uncomparable(version, other, reason)
        return unless uncomparable_pairs.add?([version, other].sort)

        Gitlab::AppLogger.error(
          message: 'DependencyManagement: failed to compare versions for remediation dismissal',
          Labkit::Fields::GL_PROJECT_ID => project.id,
          purl_type: sbom_occurrence.purl_type,
          compared_versions: [version, other],
          Labkit::Fields::ERROR_MESSAGE => reason
        )
      end

      def uncomparable_pairs
        Set.new
      end
      strong_memoize_attr :uncomparable_pairs

      # @param candidate [String]
      # @return [Boolean] true when a maintainer closed the remediated dependency at this version
      def closed_version?(candidate)
        dismissals.any? { |dismissal| same_version?(candidate, dismissal.version) }
      end

      # @param output [OutputParser::Result]
      # @return [String, nil] the version the output proposes for the remediated dependency
      def proposed_version(output)
        output.version_for(remediated_dependency_name)
      end

      # @param merge_request [MergeRequest]
      # @return [String, nil] the remediated dependency's version in the open merge request, from its title
      def current_version(merge_request)
        match = MergeRequestTitle.parse_single_dependency(merge_request.title)
        return unless match

        wanted_name = OutputParser.comparable_name(remediated_dependency_name)
        match[:version] if OutputParser.comparable_name(match[:name]) == wanted_name
      end

      # @return [String] the updater's name for the dependency, the form output.json and merge request titles use
      def remediated_dependency_name
        JobBuilder.updater_dependency_name(sbom_occurrence.package_manager, sbom_occurrence.component_name)
      end
      strong_memoize_attr :remediated_dependency_name

      # @return [Array<Dismissal>] the remediated dependency's dismissals, from its row and closed titles
      # @todo Drop titles once the backfill gives every dismissal from before the rows a row:
      #   https://gitlab.com/gitlab-org/gitlab/-/work_items/635921 (Task 5)
      def dismissals
        wanted_name = OutputParser.comparable_name(remediated_dependency_name)

        [record_dismissal, *title_dismissals].compact
          .select { |dismissal| OutputParser.comparable_name(dismissal.name) == wanted_name }
      end
      strong_memoize_attr :dismissals

      # @return [Dismissal, nil]
      def record_dismissal
        return unless record&.dismissed?
        return unless above_installed?(record.target_version)

        Dismissal.new(
          name: JobBuilder.updater_dependency_name(sbom_occurrence.package_manager, record.package_name),
          version: record.target_version,
          closed_at: record.dismissed_at,
          merge_request_reference: record.merge_request&.to_reference(project),
          source: :row
        )
      end

      # @param version [String]
      # @return [Boolean]
      # @note A parent-only bump records the installed version, which nobody proposed, and every real
      #   proposal targets a version above the installed one.
      def above_installed?(version)
        installed = sbom_occurrence.version
        return false if same_version?(version, installed)

        higher_version?(version, installed)
      end

      # @return [Array<Dismissal>] one per closed merge request whose title names a single dependency
      def title_dismissals
        merge_requests = dismissed_merge_requests
        ActiveRecord::Associations::Preloader.new(records: merge_requests, associations: [:metrics, :target_project])
          .call

        merge_requests.filter_map do |merge_request|
          match = MergeRequestTitle.parse_single_dependency(merge_request.title)
          next unless match

          Dismissal.new(
            name: match[:name],
            version: match[:version],
            closed_at: merge_request.metrics&.latest_closed_at,
            merge_request_reference: merge_request.to_reference(project),
            source: :title
          )
        end
      end

      # Rows exist only for remediations proposed since the table shipped, so the merge request
      # history below stays until the backfill in https://gitlab.com/gitlab-org/gitlab/-/work_items/635921.
      def dismissed_by_record?(output)
        return false unless record&.dismissed?

        candidate = output.version_for(
          JobBuilder.updater_dependency_name(sbom_occurrence.package_manager, record.package_name)
        )
        return false unless candidate

        !version_greater?(candidate, record.target_version)
      end

      def record
        ::DependencyManagement::Remediation.for_occurrence(project, sbom_occurrence)
      end
      strong_memoize_attr :record

      def dismissed_by_merge_request_history?(output)
        return false if dismissed_versions.empty?

        output.dependencies.all? do |dependency|
          dismissed_version = dismissed_versions[dependency.name]
          dismissed_version.present? && !version_greater?(dependency.version, dismissed_version)
        end
      end

      # { dependency_name => highest version a user dismissed }, from MR titles.
      def dismissed_versions
        dismissed_merge_requests.each_with_object({}) do |merge_request, versions|
          match = MergeRequestTitle.parse_single_dependency(merge_request.title)
          next unless match

          name = match[:name]
          version = match[:version]
          versions[name] = version if versions[name].nil? || version_greater?(version, versions[name])
        end
      end
      strong_memoize_attr :dismissed_versions

      def dismissed_merge_requests
        UserClosedRemediationsFinder
          .new(project: project)
          .for_vulnerability(vulnerability)
          .select { |mr| mr.source_branch.start_with?("#{Request::BRANCH_PREFIX}/") }
      end
      strong_memoize_attr :dismissed_merge_requests

      def version_greater?(candidate, other)
        compare_versions(candidate, other) > 0
      end

      def compare_versions(candidate, other)
        # Equal versions need no parsing, so a failure below cannot resurface the dismissed one.
        return 0 if candidate == other

        if package_type.blank?
          log_version_comparison_failure(candidate, other, 'missing package type')
          return 1
        end

        candidate_version = SemverDialects.parse_version(package_type, candidate)
        other_version = SemverDialects.parse_version(package_type, other)
        result = candidate_version <=> other_version

        return result unless result.nil?

        log_version_comparison_failure(candidate, other, 'versions not comparable')
        1
      rescue SemverDialects::Error => error
        log_version_comparison_failure(candidate, other, error.message)
        1
      end

      def log_version_comparison_failure(candidate, other, reason)
        Gitlab::AppLogger.error(
          message: 'DependencyManagement: failed to compare versions for remediation dismissal',
          project_id: project.id,
          package_type: package_type,
          candidate_version: candidate,
          dismissed_version: other,
          error: reason
        )
      end

      def package_type
        ::Enums::Sbom.semver_dialects_purl_type(purl_type)
      end

      def purl_type
        vulnerability.sbom_occurrences.first&.purl_type
      end
      strong_memoize_attr :purl_type
    end
  end
end
