# frozen_string_literal: true

module Security
  module DependencyFirewall
    class PolicyEvaluator
      include Gitlab::Utils::StrongMemoize

      def initialize(project, current_user)
        @project = project
        @current_user = current_user
      end

      # example PURL breakdown for maven/org.apache.xmlgraphics/batik-anim@1.9.1
      # name: org.apache.xmlgraphics/batik-anim
      # purl_type: maven
      # version: 1.9.1 (optional)
      # @param release_date [FetchPackageReleaseDateService::Result, nil] nil when it was not looked up
      def evaluate(
        name, purl_type:, version: nil, licenses: [], vulnerabilities: [], malicious_packages: [], release_date: nil
      )
        return [] unless Availability.access_enabled?(project)

        return [no_policies_result] if policies.empty?

        evaluate_policies(
          { name: name, purl_type: purl_type, version: version },
          licenses,
          policies,
          vulnerabilities,
          malicious_packages,
          release_date
        )
      end

      # @note Lets the caller skip the release date lookup, which becomes a database query in
      #   https://gitlab.com/gitlab-org/gitlab/-/work_items/637661.
      # @return [Boolean]
      def release_date_required?
        return false unless age_rules_enabled?

        preload_rules
        policies.any? { |security_policy| security_policy.dependency_firewall_policy.rules.any?(&:age_rule?) }
      end

      # @return [Boolean] true when the current user bypasses any enabled policy
      def bypassed?
        bypass_reasons.values.any?
      end

      # @return [Array<String>] the checksums of the enabled policies, sorted
      def policy_checksums
        policies.map(&:checksum).sort
      end

      private

      attr_reader :project, :current_user

      # Lets the caller distinguish an evaluation that happened from one that never could: with no
      # policy linked, no rule ran, so allowing is the absence of a verdict rather than a verdict.
      def no_policies_result
        build_result(::Security::DependencyFirewallPolicies::Rule::ACTION_ALLOWED,
          ::Security::DependencyFirewallPolicies::Rule::REASON_NO_POLICIES)
      end

      # @param package [Hash] with :name, :purl_type and :version
      # @param licenses [Array<String>]
      # @param policies [Array<Security::Policy>]
      # @param vulnerabilities [Array<Hash>]
      # @param malicious_packages [Array<Hash>]
      # @param release_date [FetchPackageReleaseDateService::Result, nil]
      # @return [Array<Hash>] one result per policy
      def evaluate_policies(package, licenses, policies, vulnerabilities, malicious_packages, release_date)
        metadata = {
          licenses: licenses,
          vulnerabilities: vulnerabilities,
          malicious_packages: malicious_packages,
          release_date: release_date
        }

        preload_rules

        policies.map do |security_policy|
          policy = security_policy.dependency_firewall_policy

          evaluate_policy(policy, package, metadata, bypass_reasons[security_policy.id])
            .merge(policy_name: policy.name, security_policy: security_policy)
        end
      end

      # @param policy [Security::DependencyFirewallPolicies::DependencyFirewallPolicy]
      # @param package [Hash] with :name, :purl_type and :version
      # @param metadata [Hash] with :licenses, :vulnerabilities, :malicious_packages and :release_date
      # @param bypass_reason [Symbol, nil] :user_bypassed, :token_bypassed or nil
      # @return [Hash] the policy's result
      def evaluate_policy(policy, package, metadata, bypass_reason)
        allowed = ::Security::DependencyFirewallPolicies::Rule::ACTION_ALLOWED

        return build_result(allowed, bypass_reason) if bypass_reason

        # Every rule soft-deleted leaves nothing to evaluate. Reporting REASON_NO_MATCHES here would
        # claim rules ran and matched nothing.
        if policy.rules.none?
          return build_result(allowed, ::Security::DependencyFirewallPolicies::Rule::REASON_NO_RULES)
        end

        policy_result(matching_rules(policy, package, metadata), policy.enforcement_type)
      end

      # @param policy [Security::DependencyFirewallPolicies::DependencyFirewallPolicy]
      # @param package [Hash] with :name, :purl_type and :version
      # @param metadata [Hash] with :licenses, :vulnerabilities, :malicious_packages and :release_date
      # @return [Array<Hash>] the evaluation of each rule that applies, package_version rules first
      def matching_rules(policy, package, metadata)
        package_version_rules, other_rules = policy.rules.partition(&:package_version_rule?)

        (package_version_rules + other_rules).filter_map do |rule|
          next if rule.package_version_rule? && !Availability.package_version_rules_enabled?(project)
          next if rule.age_rule? && !age_rules_enabled?

          rule.evaluate(package, metadata: metadata)&.merge(rule: rule)
        end
      end

      def age_rules_enabled?
        Availability.age_rules_enabled?(project)
      end
      strong_memoize_attr :age_rules_enabled?

      # @return [Array<Security::Policy>] the enabled policies, without their rules
      def policies
        return [] unless project

        project.security_policies.enabled.type_dependency_firewall_policy.to_a
      end
      strong_memoize_attr :policies

      # @return [void]
      def preload_rules
        ActiveRecord::Associations::Preloader.new(
          records: policies, associations: :undeleted_dependency_firewall_policy_rules
        ).call

        nil
      end

      # @return [Hash{Integer => Symbol, nil}] each policy's bypass reason for the current user, by policy ID
      def bypass_reasons
        policies.to_h do |security_policy|
          bypass_settings = security_policy.dependency_firewall_policy.bypass_settings
          reason = if bypass_settings.user_bypassed?(current_user)
                     :user_bypassed
                   elsif bypass_settings.access_token_bypassed?(current_user)
                     :token_bypassed
                   end

          [security_policy.id, reason]
        end
      end
      strong_memoize_attr :bypass_reasons

      def policy_result(matched_rules, enforcement_type)
        denied_rules = matched_rules.select { |rule| rule[:action] == ::Security::DependencyFirewallPolicies::Rule::ACTION_DENIED }
        denied_rule = denied_rules.first
        # rubocop:disable Rails/Pluck -- plain Array of evaluation hashes, not a relation
        denied_rule_objects = denied_rules.map { |rule| rule[:rule] }
        # rubocop:enable Rails/Pluck

        if denied_rule
          # Default to 'enforced' (denied) if nil/missing for security
          if enforcement_type == 'warn'
            return build_result(
              ::Security::DependencyFirewallPolicies::Rule::ACTION_WARNED,
              ::Security::DependencyFirewallPolicies::Rule::REASON_EVALUATION,
              matched_rule: denied_rule[:rule],
              matched_rules: denied_rule_objects,
              details: denied_rule[:details])
          end

          return build_result(
            ::Security::DependencyFirewallPolicies::Rule::ACTION_DENIED,
            ::Security::DependencyFirewallPolicies::Rule::REASON_EVALUATION,
            matched_rule: denied_rule[:rule],
            matched_rules: denied_rule_objects,
            details: denied_rule[:details])
        end

        if matched_rules.empty?
          return build_result(
            ::Security::DependencyFirewallPolicies::Rule::ACTION_ALLOWED,
            ::Security::DependencyFirewallPolicies::Rule::REASON_NO_MATCHES)
        end

        all_rules_exceptions = matched_rules.all? do |rule|
          rule[:action] == ::Security::DependencyFirewallPolicies::Rule::ACTION_ALLOWED &&
            rule[:reason] == ::Security::DependencyFirewallPolicies::Rule::REASON_EXCEPTION
        end

        if all_rules_exceptions
          return build_result(
            ::Security::DependencyFirewallPolicies::Rule::ACTION_ALLOWED,
            ::Security::DependencyFirewallPolicies::Rule::REASON_EXCEPTION)
        end

        build_result(
          ::Security::DependencyFirewallPolicies::Rule::ACTION_ALLOWED,
          ::Security::DependencyFirewallPolicies::Rule::REASON_EVALUATION)
      end

      def build_result(action, reason, matched_rule: nil, matched_rules: nil, details: nil)
        result = { action: action, reason: reason }
        result[:matched_rule] = matched_rule if matched_rule
        result[:matched_rules] = matched_rules if matched_rules
        result[:details] = details if details
        result
      end
    end
  end
end
