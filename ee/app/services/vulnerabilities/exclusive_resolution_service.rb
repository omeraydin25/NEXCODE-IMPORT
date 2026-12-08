# frozen_string_literal: true

module Vulnerabilities
  # Starts a resolution of a vulnerability only when no other resolution is in progress
  # (see {Vulnerabilities::ResolutionInProgress}).
  class ExclusiveResolutionService
    include ::Gitlab::ExclusiveLeaseHelpers
    include ::Gitlab::Loggable

    # The lease covers starting the session and linking it to the vulnerability. Until the link
    # exists, the next request cannot see the session.
    LEASE_TTL = 2.minutes
    LEASE_RETRIES = 5
    LEASE_SLEEP = 0.1.seconds

    # A session is running or another request is starting one.
    REASON = :resolution_in_progress
    MERGE_REQUEST_REASON = :resolution_merge_request_open

    # @param finding [Vulnerabilities::Finding] the finding of the vulnerability that the session will link to
    # @param current_user [User] the user who starts the resolution, who decides which URLs a refusal shows
    def initialize(finding, current_user:)
      @finding = finding
      @current_user = current_user
    end

    # @note Yields to start the resolution and link its session to the vulnerability.
    # @return [ServiceResponse, nil] an error when a resolution is in progress, otherwise nil. Its reason is
    #   `resolution_merge_request_open` for an open merge request and `resolution_in_progress` otherwise.
    def execute
      if enabled?
        in_lock(lease_key, ttl: LEASE_TTL, retries: LEASE_RETRIES, sleep_sec: LEASE_SLEEP) do
          resolution = ResolutionInProgress.new(finding)
          next in_progress_error(resolution) if resolution.exists?

          yield
          nil
        end
      else
        yield
        nil
      end
    rescue FailedToObtainLockError
      refuse('Another request is starting a resolution of this vulnerability. ' \
        'Wait for its session to start before you start another resolution.')
    end

    private

    attr_reader :finding, :current_user

    def enabled?
      ::Feature.enabled?(:prevent_duplicate_sast_vulnerability_resolutions, finding.project.root_ancestor)
    end

    def in_progress_error(resolution)
      workflow = resolution.workflow
      if workflow
        url = workflow.web_url if Ability.allowed?(current_user, :read_duo_workflow, workflow)

        return refuse(with_url('A session that resolves this vulnerability is already running. ' \
          'Wait for it to finish before you start another resolution.', 'Session', url), workflow: workflow)
      end

      merge_request = resolution.merge_request
      url = ::Gitlab::UrlBuilder.build(merge_request) if Ability.allowed?(current_user, :read_merge_request,
        merge_request)

      refuse(with_url('This vulnerability already has an open merge request from a resolution. ' \
        'Review or close it before you start another resolution.', 'Merge request', url),
        reason: MERGE_REQUEST_REASON, merge_request: merge_request)
    end

    def with_url(message, label, url)
      url ? "#{message} #{label}: #{url}" : message
    end

    def refuse(message, reason: REASON, workflow: nil, merge_request: nil)
      ::Gitlab::AppLogger.info(
        build_structured_payload_labkit(
          message: 'Vulnerability resolution not started: a resolution is in progress',
          vulnerability_id: finding.vulnerability_id,
          live_workflow_id: workflow&.id,
          merge_request_id: merge_request&.id
        )
      )

      ServiceResponse.error(message: message, reason: reason)
    end

    def lease_key
      "vulnerabilities:resolution_start:#{finding.vulnerability_id}"
    end
  end
end
