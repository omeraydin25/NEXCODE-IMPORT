# frozen_string_literal: true

module Security
  module DependencyFirewall
    class CreateAuditEventsService
      DEFINED_EVENT_TYPES = %i[allowed blocked warned].freeze
      FROM_CACHE_SUFFIX = ' (from cache)'

      def self.operation_label(operation)
        case operation
        when EnforcementService::PACKAGE_DOWNLOAD then 'package download'
        when EnforcementService::PACKAGE_UPLOAD   then 'package upload'
        when EnforcementService::CONTAINER_PULL   then 'container pull'
        when EnforcementService::CONTAINER_PUSH   then 'container push'
        else 'operation'
        end
      end

      # @param project [Project, nil]
      # @param purl [String]
      # @param operation [Integer]
      # @param author [User, nil]
      # @param event_type [Symbol] :allowed, :blocked or :warned
      # @param result [Hash] the policy result the event describes; unused when replaying a cached event
      # @param session_id [String, nil]
      # @param cached_event [Hash, nil] a :message and :details returned by an earlier #execute, replayed for a
      #   verdict served from the cache
      def initialize(project:, purl:, operation:, author:, event_type:, result: {}, session_id: nil, cached_event: nil)
        @project    = project
        @purl       = purl
        @operation  = operation
        @result     = result
        @author     = author
        @event_type = event_type
        @session_id = session_id
        @cached_event = cached_event
      end

      # @return [ServiceResponse] a success whose payload holds the recorded :message and :details, without the
      #   session ID, or an error when nothing was recorded
      def execute
        return ServiceResponse.error(message: 'No project to audit', reason: :no_project) unless @project

        raise ArgumentError, "Unknown DependencyFirewall event_type: #{@event_type.inspect}" \
          unless @event_type.in?(DEFINED_EVENT_TYPES)

        context = audit_context
        recorded = { message: context[:message], details: context[:additional_details].except(:session_id) }
        ::Gitlab::Audit::Auditor.audit(context)

        ServiceResponse.success(payload: recorded)
      rescue StandardError => e
        ::Gitlab::ErrorTracking.track_exception(e, project_id: @project.id, purl: @purl)

        ServiceResponse.error(message: e.message, reason: :audit_failed)
      end

      private

      def audit_context
        {
          name: event_name,
          author: @author || ::Gitlab::Audit::UnauthenticatedAuthor.new,
          scope: @project,
          target: @project,
          message: message,
          additional_details: additional_details
        }
      end

      # @return [String]
      def message
        return "#{@cached_event[:message]}#{FROM_CACHE_SUFFIX}" if @cached_event

        build_audit_message
      end

      # @return [Hash]
      def additional_details
        details = @cached_event ? @cached_event[:details].deep_symbolize_keys : evaluated_details
        # An absent key rather than a null value: see Security::DependencyFirewall::SessionId.
        details[:session_id] = @session_id if @session_id

        details
      end

      # @return [Hash]
      def evaluated_details
        {
          purl: @purl,
          operation: operation_label,
          matched_rule: @result[:matched_rule]&.to_h,
          policy_name: @result[:policy_name],
          exceeded_severities: @result.dig(:details, :exceeded),
          policies_evaluated: @result[:policies_evaluated]
        }
      end

      def event_name
        case @event_type
        when :allowed then 'dependency_firewall_allowed'
        when :blocked then 'dependency_firewall_blocked'
        when :warned  then 'dependency_firewall_warned'
        end
      end

      def build_audit_message
        policy_name = @result[:policy_name] || 'dependency firewall policy'

        case @event_type
        when :allowed
          "Allowed #{operation_label} for dependency #{@purl}#{allowed_reason_suffix}"
        when :blocked
          "Blocked #{operation_label} for dependency #{@purl} due to #{policy_name} violation" \
            "#{rule_detail_suffix}"
        when :warned
          "Warning: policy matched for #{operation_label} of dependency #{@purl} (#{policy_name})" \
            "#{rule_detail_suffix}"
        end
      end

      def allowed_reason_suffix
        policy_name = @result[:policy_name]

        case @result[:reason]
        when :user_bypassed  then %( (bypassed by user via "#{policy_name}"))
        when :token_bypassed then %( (bypassed by access token via "#{policy_name}"))
        when :exception      then %( (allowed by "#{policy_name}" exception))
        else policies_suffix
        end
      end

      def rule_detail_suffix
        exceeded = @result.dig(:details, :exceeded)
        return exceeded_suffix(exceeded) if exceeded.present?

        rule = @result[:matched_rule]
        return '' unless rule&.license_rule?

        names = rule.denied_names
        names.any? ? " (licenses: #{names.join(', ')})" : ''
      end

      def exceeded_suffix(exceeded)
        " (#{::Security::DependencyFirewallPolicies::RiskSeverityRule.format_exceeded(exceeded)})"
      end

      def policies_suffix
        policies_count = @result[:policies_evaluated]
        return '' unless policies_count

        " (#{policies_count} #{'policy'.pluralize(policies_count)} evaluated)"
      end

      def operation_label
        self.class.operation_label(@operation)
      end
    end
  end
end
