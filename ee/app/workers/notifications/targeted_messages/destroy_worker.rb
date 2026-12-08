# frozen_string_literal: true

module Notifications
  module TargetedMessages
    # No-op: targeted messages are removed and nothing enqueues this anymore. The class
    # stays until the job removal migration has shipped, so already-queued jobs drain harmlessly.
    # See https://gitlab.com/gitlab-org/gitlab/-/work_items/637388
    class DestroyWorker
      include ApplicationWorker

      data_consistency :sticky
      feature_category :acquisition
      idempotent!
      urgency :low
      defer_on_database_health_signal :gitlab_main

      def perform(targeted_message_id); end
    end
  end
end
