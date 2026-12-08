# frozen_string_literal: true

module Security
  module DependencyFirewall
    class EnforcementService
      include Gitlab::Utils::StrongMemoize

      private_class_method :new

      PACKAGE_DOWNLOAD  = 1
      PACKAGE_UPLOAD    = 2
      CONTAINER_PULL    = 3
      CONTAINER_PUSH    = 4
      PACKAGE_FORWARDED = 5

      OPERATIONS = [
        PACKAGE_DOWNLOAD,
        PACKAGE_UPLOAD,
        CONTAINER_PULL,
        CONTAINER_PUSH,
        PACKAGE_FORWARDED
      ].freeze

      SUCCESS_ALLOWED = :allowed
      SUCCESS_BLOCKED = :blocked
      SUCCESS_WARNING = :warning

      # Allow reasons worth surfacing in the audit message; a plain evaluation/no-match allow is not.
      NOTABLE_ALLOWED_REASONS = %i[user_bypassed token_bypassed exception].freeze

      RULE_LABELS = {
        'license' => 'license rule',
        'malicious' => 'malicious package rule',
        'package_version' => 'package version rule',
        'risk_severity' => 'risk severity rule'
      }.freeze

      ACTIVITY_OUTCOMES = {
        SUCCESS_ALLOWED => :allowed,
        SUCCESS_WARNING => :warned,
        SUCCESS_BLOCKED => :blocked
      }.freeze

      def self.firewall_check(project:, pkg_type:, name:, version:, operation:, current_user:, session_id: nil)
        new(
          project: project,
          pkg_type: pkg_type,
          name: name,
          version: version,
          operation: operation,
          current_user: current_user,
          session_id: session_id
        ).execute
      end

      def initialize(project:, pkg_type:, name:, version:, operation:, current_user:, session_id: nil)
        @project      = project
        @pkg_type     = pkg_type
        @name         = name
        @version      = version
        @operation    = operation
        @current_user = current_user
        # Sanitized here, at the choke point every caller passes through, rather than in one
        # caller: the keyword is public and neither recorder revalidates. Sanitizing is idempotent.
        @session_id   = ::Security::DependencyFirewall::SessionId.sanitize(session_id)
      end

      # @return [ServiceResponse]
      def execute
        # TODO: Project validation will be implemented in a future item: https://gitlab.com/gitlab-org/gitlab/-/work_items/591728
        raise ArgumentError, "DependencyFirewall: project is nil" if @project.nil?

        return response(SUCCESS_ALLOWED) unless Availability.enforced_for?(@project)

        raise ArgumentError, "DependencyFirewall: pkg_type is blank" if @pkg_type.blank?
        raise ArgumentError, "DependencyFirewall: name is blank" if @name.blank?

        unless OPERATIONS.include?(@operation)
          raise ArgumentError, "DependencyFirewall: operation #{@operation.inspect} is not valid"
        end

        start_time = Time.current
        return replay(cached_verdict, start_time) if cached_verdict

        metadata = package_metadata
        release_date = fetch_release_date
        enforce_policy(
          metadata.license_names,
          metadata.vulnerabilities,
          metadata.malicious_packages,
          release_date,
          start_time
        )
      end

      private

      # @return [PackageMetadataCache::Entry]
      def package_metadata
        return fetch_package_metadata unless caches_enabled?

        cache = PackageMetadataCache.new(
          root_namespace_id: @project.root_ancestor.id, purl_type: @pkg_type, name: @name, version: @version
        )
        cached = cache.read
        @pmdb_cache = cached ? 'hit' : 'miss'
        return cached if cached

        fetch_package_metadata.tap { |metadata| metadata.expires_at = cache.write(metadata) }
      end
      strong_memoize_attr :package_metadata

      # @return [Boolean]
      def caches_enabled?
        Feature.enabled?(:dependency_firewall_package_metadata_cache, @project.root_ancestor)
      end
      strong_memoize_attr :caches_enabled?

      # @return [PackageMetadataCache::Entry]
      def fetch_package_metadata
        PackageMetadataCache::Entry.new(
          license_names: fetch_licenses.filter_map { |license| license[:name] },
          vulnerabilities: fetch_vulnerabilities.map { |vulnerability| vulnerability.slice(:id, :severity) },
          malicious_packages: fetch_malicious.map { |entry| { advisory_xid: entry[:advisory].advisory_xid } }
        )
      end

      # @return [PolicyEvaluator]
      def policy_evaluator
        ::Security::DependencyFirewall::PolicyEvaluator.new(@project, @current_user)
      end
      strong_memoize_attr :policy_evaluator

      # @return [VerdictCache, nil] nil when the flag is off or the user bypasses a policy, since a
      #   bypassed verdict is the user's own
      def verdict_cache
        return unless caches_enabled?
        return if policy_evaluator.bypassed?

        VerdictCache.new(
          project_id: @project.id, operation: @operation, pkg_type: @pkg_type, name: @name, version: @version,
          policy_state: [
            *policy_evaluator.policy_checksums,
            Availability.package_version_rules_enabled?(@project),
            Availability.age_rules_enabled?(@project)
          ]
        )
      end
      strong_memoize_attr :verdict_cache

      # @return [VerdictCache::Entry, nil]
      def cached_verdict
        verdict_cache&.read
      end
      strong_memoize_attr :cached_verdict

      # @param entry [VerdictCache::Entry]
      # @param start_time [ActiveSupport::TimeWithZone]
      # @return [ServiceResponse]
      def replay(entry, start_time)
        if entry.tracked
          track_event(entry.status, start_time, rule_type: entry.rule_type)
          record_activity(ACTIVITY_OUTCOMES.fetch(entry.status), entry.rule_id)
          replay_audit(entry)
        end

        case entry.status
        when SUCCESS_BLOCKED then error_response(entry.message, SUCCESS_BLOCKED)
        when SUCCESS_WARNING then ServiceResponse.success(payload: { status: SUCCESS_WARNING, message: entry.message })
        else response(SUCCESS_ALLOWED)
        end
      end

      # @param entry [VerdictCache::Entry]
      # @return [void]
      def replay_audit(entry)
        CreateAuditEventsService.new(
          project: @project, purl: build_purl, operation: @operation, author: @current_user,
          event_type: ACTIVITY_OUTCOMES.fetch(entry.status), session_id: @session_id,
          cached_event: { message: entry.audit_message, details: entry.audit_details }
        ).execute

        nil
      end

      # @param status [Symbol]
      # @param tracked [Boolean] whether the evaluation recorded an analytics event and activity
      # @param rule_type [String, nil]
      # @param rule_id [Integer, nil]
      # @param message [String, nil]
      # @param audit [ServiceResponse, nil] the evaluation's audit event. A tracked verdict whose audit event was
      #   not recorded is not cached, so the next request records its own.
      # @return [void]
      def cache_verdict(status, tracked:, rule_type: nil, rule_id: nil, message: nil, audit: nil)
        return if tracked && !audit&.success?

        verdict_cache&.write(
          VerdictCache::Entry.new(
            status: status, tracked: tracked, rule_type: rule_type, rule_id: rule_id, message: message,
            audit_message: audit&.payload&.dig(:message), audit_details: audit&.payload&.dig(:details)
          ),
          expires_in: verdict_expires_in
        )

        nil
      end

      # @return [Numeric] seconds, no later than the package metadata the verdict came from expires
      def verdict_expires_in
        expires_at = package_metadata.expires_at
        return VerdictCache::TTL.to_i unless expires_at

        [VerdictCache::TTL.to_i, expires_at - Time.current].min
      end

      def fetch_licenses
        FetchPackageLicensesService.new(
          name: @name,
          purl_type: @pkg_type,
          version: @version
        ).execute
      end

      def fetch_vulnerabilities
        FetchPackageVulnerabilitiesService.new(
          name: @name,
          purl_type: @pkg_type,
          version: @version
        ).execute
      end

      def fetch_malicious
        FetchPackageMaliciousService.new(
          name: @name,
          purl_type: @pkg_type,
          version: @version
        ).execute
      end

      # @note Not in PackageMetadataCache: only projects with an age rule need it.
      # @return [FetchPackageReleaseDateService::Result, nil] nil when the request has no version
      #   or no age rule applies
      def fetch_release_date
        return if @version.blank?
        return unless policy_evaluator.release_date_required?

        FetchPackageReleaseDateService.new(
          name: @name,
          purl_type: @pkg_type,
          version: @version
        ).execute
      end

      # @param license_names [Array<String>]
      # @param vulnerabilities [Array<Hash>]
      # @param malicious_packages [Array<Hash>]
      # @param release_date [FetchPackageReleaseDateService::Result, nil]
      # @param start_time [ActiveSupport::TimeWithZone]
      # @return [ServiceResponse]
      def enforce_policy(license_names, vulnerabilities, malicious_packages, release_date, start_time)
        results = Array(
          policy_evaluator.evaluate(@name,
            purl_type: @pkg_type,
            version: @version,
            licenses: license_names,
            vulnerabilities: vulnerabilities,
            malicious_packages: malicious_packages,
            release_date: release_date)
        )

        audit_bypasses(results)

        denied = first_result_with(results, ::Security::DependencyFirewallPolicies::Rule::ACTION_DENIED)
        if denied
          message = build_violation_message(denied)
          rule = denied[:matched_rule]
          audit_response = audit(:blocked, denied)
          track_event(SUCCESS_BLOCKED, start_time, rule_type: rule&.type)
          record_activity(:blocked, rule&.rule_id)
          record_prevented_entities(results, vulnerabilities)
          cache_verdict(SUCCESS_BLOCKED, tracked: true, rule_type: rule&.type, rule_id: rule&.rule_id, message: message,
            audit: audit_response)
          return error_response(message, SUCCESS_BLOCKED)
        end

        warned = first_result_with(results, ::Security::DependencyFirewallPolicies::Rule::ACTION_WARNED)
        if warned
          rule = warned[:matched_rule]
          audit_response = audit(:warned, warned)
          track_event(SUCCESS_WARNING, start_time, rule_type: rule&.type)
          record_activity(:warned, rule&.rule_id)
          record_prevented_entities(results, vulnerabilities)
          cache_verdict(SUCCESS_WARNING, tracked: true, rule_type: rule&.type, rule_id: rule&.rule_id,
            message: build_violation_message(warned), audit: audit_response)
          return response(SUCCESS_WARNING, result: warned)
        end

        # "Allow" outcomes due to certain reasons like absence of rules/policy should not be reported in
        # the audit log to avoid noise
        if nothing_evaluated?(results)
          cache_verdict(SUCCESS_ALLOWED, tracked: false)
          return response(SUCCESS_ALLOWED)
        end

        audit_response = audit(:allowed, notable_allowed_result(results))
        track_event(SUCCESS_ALLOWED, start_time)
        record_activity(:allowed, nil)
        cache_verdict(SUCCESS_ALLOWED, tracked: true, audit: audit_response)

        response(SUCCESS_ALLOWED)
      end

      # @param results [Array<Hash>] one evaluation result per policy
      # @param action [Symbol]
      # @return [Hash, nil] the first result with the action, preferring a package_version rule match
      def first_result_with(results, action)
        matching = results.select { |result| result[:action] == action }
        matching.find { |result| result[:matched_rule]&.package_version_rule? } || matching.first
      end

      # @param results [Array<Hash>] one evaluation result per policy
      # @param vulnerabilities [Array<Hash>]
      # @return [void]
      # @note One ledger entry per denying rule, so each rule type's card counts it. Never breaks enforcement.
      def record_prevented_entities(results, vulnerabilities)
        purl = build_purl
        return if purl.length > 512 # over-limit identifiers would poison the flush batch

        seen_at = Time.current

        results.each do |result|
          blocked = result[:action] == ::Security::DependencyFirewallPolicies::Rule::ACTION_DENIED
          warned = result[:action] == ::Security::DependencyFirewallPolicies::Rule::ACTION_WARNED
          next unless blocked || warned

          Array(result[:matched_rules]).each do |rule|
            # Types the ledger enum does not map would raise in the buffer and skip later rules.
            rule_type = ::Security::DependencyFirewallPolicyRule.types[rule.type]
            next unless rule_type

            ::Security::DependencyFirewallPreventedPackage.write_buffer.add(
              project_id: @project.id,
              rule_type: rule_type,
              identifier: purl,
              seen_at: seen_at,
              blocked: blocked,
              warned: warned,
              severity: prevented_severity(rule, vulnerabilities)
            )
          end
        end

        nil
      rescue StandardError => e
        ::Gitlab::ErrorTracking.track_exception(e, project_id: @project.id)
        nil
      end

      # Highest non-excepted advisory severity ('none' maps to 'unknown'); nil for rule types without one.
      def prevented_severity(rule, vulnerabilities)
        return unless ::Security::DependencyFirewallPolicyRule.severity_carrying_types.include?(rule.type)

        rule.non_excepted_vulnerabilities(vulnerabilities).filter_map do |vuln|
          ::Enums::Vulnerability.severity_levels[::Enums::Vulnerability.parse_severity_level(vuln[:severity])]
        end.max
      end

      def nothing_evaluated?(results)
        results.all? { |result| ::Security::DependencyFirewallPolicies::Rule.non_evaluation_reason?(result[:reason]) }
      end

      # Surfaces the reason a package was allowed (bypass or exception) so the audit log can
      # describe it. Falls back to an empty result for a plain allow, keeping the generic message.
      def notable_allowed_result(results)
        results.find { |result| NOTABLE_ALLOWED_REASONS.include?(result[:reason]) } || {}
      end

      # @param status [Symbol] SUCCESS_ALLOWED or SUCCESS_WARNING
      # @param result [Hash, nil] the matched rule result whose violation message to include
      # @return [ServiceResponse]
      def response(status, result: nil)
        payload = { status: status }
        payload[:message] = build_violation_message(result) if result
        payload[:pmdb_cache] = @pmdb_cache if @pmdb_cache

        ServiceResponse.success(payload: payload)
      end

      # @param message [String]
      # @param reason [Symbol]
      # @return [ServiceResponse]
      def error_response(message, reason)
        ServiceResponse.error(message: message, reason: reason, payload: { pmdb_cache: @pmdb_cache }.compact)
      end

      # Single line, as it becomes the reason in the evaluation response. Everything interpolated
      # is config-derived; a rule deriving `details` externally must sanitize it.
      def build_violation_message(result)
        base = "Package '#{@name}' violates '#{result[:policy_name]}' policy"
        rule_label = RULE_LABELS[result[:matched_rule]&.type]
        base = "#{base} (#{rule_label})" if rule_label
        exceeded = result.dig(:details, :exceeded)
        reason = result.dig(:details, :reason)
        return "#{base}: #{reason}" if exceeded.blank? && reason.present?
        return base if exceeded.blank?

        counts = ::Security::DependencyFirewallPolicies::RiskSeverityRule.format_exceeded(exceeded)

        "#{base}: vulnerability count #{'threshold'.pluralize(exceeded.size)} exceeded (#{counts})"
      end

      # @param event_type [Symbol]
      # @param result [Hash]
      # @return [ServiceResponse] the audit event's result, whose payload the verdict cache stores
      def audit(event_type, result)
        purl = build_purl

        CreateAuditEventsService.new(
          project: @project, purl: purl, operation: @operation,
          result: result, author: @current_user, event_type: event_type,
          session_id: @session_id
        ).execute
      end

      def audit_bypasses(results)
        AuditBypassesService.new(
          @project, current_user: @current_user, results: results, purl: build_purl,
          operation: @operation, session_id: @session_id
        ).execute
      end

      # Records block/warn/allow activity for the dependency firewall dashboard. rule_id is nil
      # for allowed outcomes. Best-effort: a counter failure must never break package enforcement.
      #
      # @param outcome [Symbol] :allowed, :warned or :blocked
      # @param rule_id [Integer, nil]
      # @return [void]
      def record_activity(outcome, rule_id)
        ::Security::DependencyFirewallActivityStat.increment!(
          rule_id: rule_id,
          project_id: @project.id,
          outcome: outcome
        )

        nil
      rescue StandardError => e
        ::Gitlab::ErrorTracking.track_exception(e, project_id: @project.id, outcome: outcome, rule_id: rule_id)

        nil
      end

      # @param outcome [Symbol]
      # @param start_time [ActiveSupport::TimeWithZone]
      # @param rule_type [String, nil]
      # @return [void]
      def track_event(outcome, start_time, rule_type: nil)
        service_params = {
          operation: @operation,
          outcome: outcome,
          rule_type: rule_type,
          namespace: @project.namespace,
          cache_hit: cache_hit,
          runtime_ms: calculate_runtime_ms(start_time),
          purl: build_purl,
          session_id: @session_id,
          pmdb_cache: @pmdb_cache
        }

        CreateEventService.new(@project, @current_user, service_params).execute

        nil
      end

      def build_purl
        "pkg:#{@pkg_type}/#{@name}@#{@version}"
      end

      # @return [Boolean]
      def cache_hit
        cached_verdict.present?
      end

      def calculate_runtime_ms(start_time)
        ((Time.current - start_time) * 1000).to_i
      end
    end
  end
end
