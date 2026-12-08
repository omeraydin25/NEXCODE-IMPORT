# frozen_string_literal: true

module Dora
  module Watchers
    class DeploymentWatcher
      attr_reader :deployment, :event

      def initialize(deployment, event)
        @deployment = deployment
        @event = event
      end

      def process
        env_id = deployment.environment_id
        refresh_date = deployment.finished_at.to_date.iso8601
        project = deployment.project

        deployment.run_after_commit_or_now do
          Gitlab::ApplicationContext.with_context(project: project, organization: project.organization) do
            # LinkMergeRequestWorker calls this after linking, so no delay is needed.
            ::Dora::DailyMetrics::RefreshWorker.perform_async(env_id, refresh_date)
          end
        end
      end
    end
  end
end
