# frozen_string_literal: true

module Ai
  module FileAttachments
    # The flag gates everything. Then, on GitLab.com, the top-level group decides,
    # failing closed without one. Elsewhere the instance setting decides.
    def self.allowed?(namespace, user:)
      return false unless ::Feature.enabled?(:dap_web_chat_file_attachments, user)

      if ::Gitlab::Saas.feature_available?(:gitlab_com_subscriptions)
        !!namespace&.root_ancestor&.duo_workflow_file_attachments_enabled
      else
        ::Ai::Setting.for_current_or_default_organization.duo_workflow_file_attachments_enabled
      end
    end
  end
end
