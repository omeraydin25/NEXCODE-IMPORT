# frozen_string_literal: true

module Security
  module MergeRequestApprovalPolicies
    # Evaluates license policy violations for reports that may contain SPDX
    # compound expressions (e.g. "MIT AND Apache-2.0") rather than plain license names.
    #
    # Supports both denylist and allowlist policies, AND, OR, WITH, and PLUS expressions,
    # single-identifier licenses, and LicenseRef/DocumentRef matching rules (including
    # LicenseRef wildcard).
    class LicenseExpressionChecker
      include Gitlab::InternalEventsTracking
      include Security::LicenseOverrides::Shared
      include Gitlab::SPDX::PolicyLicenseMatching
      include Gitlab::SPDX::ExpressionParsing

      def initialize(project, report, target_branch_report, approval_policy_source)
        @project = project
        @report = report
        @target_branch_report = target_branch_report
        @approval_policy_source = approval_policy_source
      end

      def denied_licenses_with_dependencies
        policy_denied_licenses = policy_licenses["denied"]
        policy_allowed_licenses = policy_licenses["allowed"]

        licenses_violating_policy =
          if policy_allowed_licenses.present?
            track_policy_enforcement_events('allowlist')
            check_allowed_licenses(policy_allowed_licenses)
          elsif policy_denied_licenses.present?
            track_policy_enforcement_events('denylist')
            check_denied_licenses(policy_denied_licenses)
          end

        return unless licenses_violating_policy.present?

        license_dependencies_map(licenses_violating_policy)
      end

      private

      attr_reader :project, :report, :target_branch_report, :approval_policy_source

      def policy_licenses
        approval_policy_source&.licenses || {}
      end

      def license_dependencies_map(licenses_violating_policy)
        licenses_violating_policy_map = Hash.new { |h, k| h[k] = Set.new }

        licenses_violating_policy.each do |license|
          licenses_violating_policy_map[license.name] += license.dependencies.map(&:name)
        end

        licenses_violating_policy_map.deep_transform_values(&:to_a)
      end

      def check_allowed_licenses(policy_allowed_licenses)
        allowed_names = policy_allowed_licenses.pluck("name") # rubocop: disable CodeReuse/ActiveRecord -- Not an ActiveRecord
        exceptions_map = package_exceptions_map(policy_allowed_licenses)

        licenses_to_check.select { |license| violates_allowlist?(license, allowed_names, exceptions_map) }
      end

      def check_denied_licenses(policy_denied_licenses)
        denied_names = policy_denied_licenses.pluck("name") # rubocop: disable CodeReuse/ActiveRecord -- Not an ActiveRecord
        exceptions_map = package_exceptions_map(policy_denied_licenses)

        licenses_to_check.select { |license| violates_denylist?(license, denied_names, exceptions_map) }
      end

      def violates_allowlist?(license, allowed_names, exceptions_map)
        node = parse_expression(license.name).node

        return true unless evaluate(node, allowed_names)
        return false if exceptions_map.empty?

        license.dependencies.any? do |dependency|
          !evaluate(node, applicable_license_names(allowed_names, dependency, exceptions_map))
        end
      end

      def violates_denylist?(license, denied_names, exceptions_map)
        node = parse_expression(license.name).node

        return evaluate_violation(node, denied_names) if exceptions_map.empty?

        license.dependencies.any? do |dependency|
          evaluate_violation(node, applicable_license_names(denied_names, dependency, exceptions_map))
        end
      end

      def package_exceptions_map(policy_licenses)
        policy_licenses.each_with_object({}) do |license, map|
          purls = excluded_packages_for_license(license)
          map[license["name"]] = purls if purls.present?
        end
      end

      def excluded_packages_for_license(license)
        license.dig("packages", "excluding", "purls")
      end

      def applicable_license_names(license_names, dependency, exceptions_map)
        return license_names if dependency.purl.blank?

        license_names.reject do |license_name|
          dependency_excepted_for_license?(dependency, license_name, exceptions_map)
        end
      end

      def dependency_excepted_for_license?(dependency, license_name, exceptions_map)
        purls = exceptions_map[license_name]
        purls.present? && purl_excepted?(dependency, purls)
      end

      def purl_excepted?(dependency, excluding_purls)
        purl = dependency.purl
        return false if purl.blank?

        excluding_purls.any? { |excluded_purl| purl.start_with?(excluded_purl) }
      end

      def licenses_to_check
        base_licenses = if only_newly_detected?
                          diff = target_branch_report
                            .diff_with_including_new_dependencies_for_unchanged_licenses(report)
                          diff[:added]
                        elsif include_newly_detected?
                          report.licenses + target_branch_report.licenses
                        else
                          target_branch_report.licenses
                        end

        apply_license_overrides(base_licenses)
      end
      strong_memoize_attr :licenses_to_check

      # Defense-in-depth: applies license overrides at the approval evaluation layer.
      # The primary override injection happens upstream in SbomScanner#report, which feeds
      # both the MR security widget and this checker. This secondary application ensures
      # overrides are enforced even if the SbomScanner path is bypassed or the report
      # is constructed from a different source.
      # Can be removed entirely (along with active_overrides, find_override_for,
      # rebuild_license, build_override_license, and build_license_with_deps) once
      # SbomScanner injection is confirmed as the stable canonical path.
      def apply_license_overrides(licenses)
        overrides = active_overrides
        return licenses if overrides.blank?

        overridden_deps = Hash.new { |h, k| h[k] = [] }
        result_licenses = []

        licenses.each do |license|
          remaining_deps = []

          license.dependencies.each do |dep|
            override = find_override_for(dep, license, overrides)

            if override
              overridden_deps[override['license']] << dep
            else
              remaining_deps << dep
            end
          end

          next if remaining_deps.empty?

          result_licenses << rebuild_license(license, remaining_deps)
        end

        overridden_deps.each do |license_name, deps|
          result_licenses << build_override_license(license_name, deps)
        end

        result_licenses
      end

      def active_overrides
        return [] unless ::Security::LicenseOverrideApplicator.experiment_enabled_for_project?(project)

        approval_policy_source&.resolved_approval_policy_rule&.license_overrides || []
      end
      strong_memoize_attr :active_overrides

      def find_override_for(dependency, license, overrides)
        return unless dependency.purl.present?

        overrides.find do |override|
          purl_matches = purl_matches?(dependency.purl, override['purl'])
          mode = override.fetch('mode', MODES[:patch])
          mode_applies = mode == MODES[:overwrite] || license.id.blank? || license.name == 'unknown'

          purl_matches && mode_applies
        end
      end

      def rebuild_license(original, deps)
        build_license_with_deps(id: original.id, name: original.name, url: original.url, deps: deps)
      end

      def build_override_license(name, deps)
        spdx_id, resolved_name, url = resolve_license_identity(name)
        build_license_with_deps(id: spdx_id, name: resolved_name, url: url || '', deps: deps)
      end

      def build_license_with_deps(id:, name:, url:, deps:)
        new_license = Gitlab::Ci::Reports::LicenseScanning::License.new(id: id, name: name, url: url)

        deps.each do |dep|
          new_license.add_dependency(
            name: dep.name, purl_type: dep.purl_type, version: dep.version,
            package_manager: dep.package_manager, path: dep.path
          )
        end

        new_license
      end

      def only_newly_detected?
        license_states == [ApprovalProjectRule::NEWLY_DETECTED]
      end

      def include_newly_detected?
        license_states.include?(ApprovalProjectRule::NEWLY_DETECTED)
      end

      def license_states
        approval_policy_source&.license_states || []
      end
      strong_memoize_attr :license_states

      def track_policy_enforcement_events(licenses_list_type)
        Gitlab::InternalEvents.with_batched_redis_writes do
          track_internal_event(
            'enforce_approval_policies_with_package_exceptions_in_project',
            project: project,
            additional_properties: {
              label: licenses_list_type
            }
          )

          next unless report_contains_license_expression?

          track_internal_event(
            'enforce_approval_policies_with_license_expressions_in_project',
            project: project,
            additional_properties: {
              label: licenses_list_type
            }
          )
        end
      end

      def report_contains_license_expression?
        licenses_to_check.any? { |license| license_expression?(license.name) }
      end

      def license_expression?(name)
        node = parse_expression(name).node

        ::Gitlab::SPDX::ExpressionEvaluator::COMPOUND_NODE_TYPES.include?(node.type) ||
          license_ref_identifier?(name) ||
          document_ref_identifier?(name)
      end
    end
  end
end
