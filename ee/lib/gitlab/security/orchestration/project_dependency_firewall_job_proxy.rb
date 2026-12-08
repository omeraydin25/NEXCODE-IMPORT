# frozen_string_literal: true

module Gitlab
  module Security
    module Orchestration
      # Builds the before/after_script that start a per-job Dependency Firewall proxy and report what
      # it blocked. JobProxyProcessor wraps them around each job when a policy applies.
      class ProjectDependencyFirewallJobProxy
        # Pinned glab release and the SHA-256 of each linux tarball, so the job verifies the download
        # before running it. Updated only when moving to a new glab release (bump all three together).
        CLI_VERSION = '1.131.0'
        CLI_SHA256_AMD64 = '580dbca43835b47267e512476a442f6b2e8785a82b26ccacee22bd7010662b2d'
        CLI_SHA256_ARM64 = '7c4befd271203745b674caae2a69590ea5f9c6e5dee78bd3b40ba0e2a7c74749'

        # Sibling .sh files so they can be shellcheck-linted and tested as shell; `scripts` prepends
        # the pinned version and checksums as shell variables.
        PROXY_BOOTSTRAP = File.read(File.join(__dir__, 'project_dependency_firewall_job_proxy_bootstrap.sh')).freeze
        SUMMARY_AFTER_SCRIPT = File.read(File.join(__dir__, 'project_dependency_firewall_job_proxy_summary.sh')).freeze

        def initialize(project)
          @project = project
        end

        def scripts
          return unless ::Feature.enabled?(:dependency_firewall_native_enablement_proxy, project)
          return unless ::Security::DependencyFirewall::Availability.enforced_for?(project)
          return unless applicable_policy?

          pins = "DFW_CLI_VERSION=#{CLI_VERSION}\n" \
            "DFW_CLI_SHA256_AMD64=#{CLI_SHA256_AMD64}\n" \
            "DFW_CLI_SHA256_ARM64=#{CLI_SHA256_ARM64}\n"
          { before_script: ["#{pins}#{PROXY_BOOTSTRAP}"], after_script: [SUMMARY_AFTER_SCRIPT] }
        end

        private

        attr_reader :project

        def applicable_policy?
          scope_checker = ::Security::SecurityOrchestrationPolicies::PolicyScopeChecker.new(project: project)

          ::Gitlab::Security::Orchestration::ProjectPolicyConfigurations.new(project).all.any? do |config|
            (config.active_dependency_firewall_policies || []).any? do |policy|
              scope_checker.policy_applicable?(policy, configuration: config)
            end
          end
        end
      end
    end
  end
end
