# frozen_string_literal: true

module Ai
  module DuoWorkflows
    # Who one run acts as: the user, or the flow's service account. Per run, not per session,
    # because a session can move between runtimes and each runtime supports different identities.
    class RunIdentity
      SUPPORTED = {
        ci: %i[service_account],
        workhorse: %i[user service_account]
      }.freeze

      attr_reader :workflow, :runtime, :service_account

      def initialize(workflow, runtime:)
        @workflow = workflow
        @runtime = runtime.to_sym
        @service_account = workflow.service_account
      end

      def service_account?
        service_account.present?
      end

      # @return [ServiceResponse, nil]
      def refusal
        unless SUPPORTED.fetch(runtime).include?(kind)
          return error("Service account is required for #{runtime.to_s.upcase} execution", :unsupported_identity)
        end

        # A service account acts through its project membership.
        return unless service_account? && workflow.project.nil?

        error('Only project-level workflow is supported', :unsupported_identity)
      end

      private

      def kind
        service_account? ? :service_account : :user
      end

      def error(message, reason)
        ServiceResponse.error(message: message, reason: reason)
      end
    end
  end
end
