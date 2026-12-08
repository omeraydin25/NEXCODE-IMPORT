# frozen_string_literal: true

module Ai
  module DuoWorkflows
    module AgentPresence
      def self.enabled?(root)
        Feature.enabled?(:agent_presence_consolidation, root)
      end

      def self.session_user_as_author?(root)
        enabled?(root) && Feature.enabled?(:agent_presence_note_author, root)
      end

      def self.output_author(posting_user, service_account_id:, session_user:, root:)
        return posting_user unless service_account_id && posting_user.id == service_account_id
        return posting_user unless session_user_as_author?(root)

        session_user
      end
    end
  end
end
