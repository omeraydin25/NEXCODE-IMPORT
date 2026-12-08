# frozen_string_literal: true

module Ai
  module DapFactory
    class SyncWorker
      include ApplicationWorker
      include ::Gitlab::Loggable

      LeaseTakenError = Class.new(::Gitlab::SidekiqMiddleware::RetryError)
      LEASE_RETRY_DELAY = 30.seconds

      data_consistency :sticky
      urgency :low
      worker_has_external_dependencies!

      sidekiq_retry_in do |_count, exception|
        LEASE_RETRY_DELAY.to_i if exception.is_a?(LeaseTakenError)
      end

      deduplicate :until_executed
      idempotent!

      defer_on_database_health_signal :gitlab_main_org,
        [:ai_catalog_items, :ai_catalog_item_versions, :ai_flow_triggers], 5.minutes

      feature_category :dap_triggers

      def perform(project_id, user_id, oldrev, newrev, _ref)
        project = Project.find_by_id(project_id)
        return unless project
        return unless ::Gitlab::Ai::SoftwareFactory.available?(project)
        return unless configuration_modified?(project, oldrev, newrev)

        user = User.find_by_id(user_id)
        return unless user

        result = sync_or_publish(project, user, newrev)
        return if result.success?

        raise LeaseTakenError, result.message if result.reason == :lease_taken

        log_failure(project, result)
      end

      private

      def publishing?(project)
        ConfigurationFile.publishing?(project)
      end

      def sync_or_publish(project, user, newrev)
        return SyncService.new(project: project, current_user: user).execute unless publishing?(project)

        ::Ai::Catalog::SoftwareFactories::PublishService.new(project: project, current_user: user, newrev: newrev)
          .execute
      end

      # Reading the file's blob at both commits is one Gitaly call for one path, so its cost does not
      # grow with the size of the push. It also raises where modified_paths rescues a Gitaly failure
      # and returns nothing, which would skip a real change instead of retrying it.
      def configuration_modified?(project, oldrev, newrev)
        return false if ::Gitlab::Git.blank_ref?(newrev)

        path = ::Gitlab::Ai::DapFactory::Configuration::PATH
        revisions = [oldrev, newrev].reject { |revision| ::Gitlab::Git.blank_ref?(revision) }
        blobs = project.repository.blobs_at(revisions.map { |revision| [revision, path] }, blob_size_limit: 0)
          .to_h { |blob| [blob.commit_id, blob.id] }

        blobs[oldrev] != blobs[newrev]
      end

      def log_failure(project, result)
        message = if publishing?(project)
                    'Software Factory did not publish the configuration'
                  else
                    'DAP Factory Sync did not apply the configuration'
                  end

        ::Gitlab::AppJsonLogger.warn(
          build_structured_payload_labkit(
            Labkit::Fields::LOG_MESSAGE => "#{message}: #{result.reason}",
            Labkit::Fields::GL_PROJECT_ID => project.id,
            Labkit::Fields::ERROR_MESSAGE => result.message
          )
        )
      end
    end
  end
end
