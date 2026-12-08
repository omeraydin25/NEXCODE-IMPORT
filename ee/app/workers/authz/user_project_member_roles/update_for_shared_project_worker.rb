# frozen_string_literal: true

module Authz
  module UserProjectMemberRoles
    # No-op: nothing reads user_project_member_roles and nothing enqueues this anymore. The class
    # stays until the job removal migration has shipped, so already-queued jobs drain harmlessly.
    # See https://gitlab.com/gitlab-org/gitlab/-/issues/572176
    class UpdateForSharedProjectWorker
      include ApplicationWorker

      urgency :high
      data_consistency :sticky
      deduplicate :until_executed, if_deduplicated: :reschedule_once, including_scheduled: true
      idempotent!

      feature_category :permissions

      def perform(project_group_link_id); end
    end
  end
end
