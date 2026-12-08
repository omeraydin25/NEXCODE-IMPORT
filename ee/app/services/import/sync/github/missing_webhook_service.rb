# frozen_string_literal: true

module Import
  module Sync
    module Github
      # A personal access token can't be refreshed or re-authorized in the browser. GitHub answers 403 when it lacks
      # the webhook permission and 404 when it can't see the repository. Updates still arrive through the repair
      # pass, so the repository stays connected rather than being disconnected over either. This logs that case and,
      # during an import, records it as a non-fatal import failure.
      class MissingWebhookService
        # Recorded instead of the Octokit error, whose message is the raw GitHub request and response.
        Error = Class.new(StandardError)

        # @param error_source [String] the caller, for the log line and the import failure
        # @param record_failure [Boolean] whether to record an import failure. Only an import has one to record:
        #   a later restore would add a failure row to a project whose import finished long ago.
        def initialize(project, error_source:, record_failure: true)
          @project = project
          @error_source = error_source
          @record_failure = record_failure
        end

        # @param exception [Octokit::Error] the error GitHub answered with
        # @return [String] the user-facing message
        def execute(exception)
          Gitlab::GithubImport::Logger.warn(
            Labkit::Fields::LOG_MESSAGE => 'could not create GitHub webhook, ' \
              'sync repository stays connected without a webhook',
            Labkit::Fields::GL_PROJECT_ID => project.id,
            Labkit::Fields::ERROR_TYPE => exception.class.name,
            error_source: error_source
          )

          message = user_message
          track_failure(message) if record_failure

          message
        end

        private

        attr_reader :project, :error_source, :record_failure

        # @note A token without the webhook permission is an expected case, so it is not sent to error tracking.
        def track_failure(message)
          Gitlab::Import::ImportFailureService.track(
            project_id: project.id,
            exception: Error.new(message),
            error_source: error_source,
            fail_import: false,
            capture_exception: false
          )
        end

        def user_message
          s_('GithubImport|Updates are not received instantly because GitHub did not allow creating a ' \
            'webhook. Changes are checked on a schedule instead. Use a token that can manage repository ' \
            'webhooks to receive them sooner.')
        end
      end
    end
  end
end
