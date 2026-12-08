# frozen_string_literal: true

module Ai
  module Compliance
    module Anthropic
      # Reads one page of an integration's Claude Code session list, records the sessions it
      # can attribute to a GitLab user, then enqueues itself for the next page. A broken walk
      # is not resumed: the next scheduled run re-reads from the last completed walk, which is
      # why retries are off.
      class SyncSessionsWorker
        include ApplicationWorker

        WINDOW = 12.hours
        SYNC_OVERLAP = 1.hour
        # A chosen bound on how far a catch-up walk reaches back, not a documented Anthropic limit.
        MAX_LOOKBACK = 7.days
        PRODUCT_SURFACE = 'claude_code'
        CONCURRENCY_LIMIT = 10

        data_consistency :sticky
        feature_category :ai_governance
        # :throttled, not :low: concurrency_limit buffering counts toward :low's queueing target.
        urgency :throttled
        idempotent!
        worker_has_external_dependencies!
        concurrency_limit -> { CONCURRENCY_LIMIT }
        defer_on_database_health_signal :gitlab_main, [:ai_governance_sessions]
        sidekiq_options retry: 0

        # @param integration_id [Integer] id of the Ai::Compliance::Anthropic::Integration
        # @param page_token [String, nil] Anthropic list page token; nil starts a new walk
        # @param params [Hash] 'updated_at_gte' carries the walk's window start, so every
        #   page of one walk asks for the same window; 'walk_started_at' carries when its first page ran
        def perform(integration_id, page_token = nil, params = {})
          integration = ::Ai::Compliance::Anthropic::Integration.find_by_id(integration_id)
          return unless integration&.enabled?
          return unless Feature.enabled?(:claude_code_compliance_api_ingestion, integration.namespace)

          window_start = params['updated_at_gte'] || walk_start(integration).utc.iso8601
          walk_started_at = params['walk_started_at'] || Time.current.utc.iso8601
          page = ::Ai::Compliance::Anthropic::Client.new(api_key: integration.api_key).local_sessions(
            updated_at_gte: window_start,
            limit: ::Ai::Compliance::Anthropic::Client::MAX_SESSIONS_LIMIT,
            page: page_token
          )

          ingest(integration, page.data)

          if page.next_page.blank?
            # The walk's start, not its end: the next walk then also re-reads sessions updated during this one.
            integration.record_sync_success!(walk_started_at)
            log_extra_metadata_on_done(:walk_completed, true)
          else
            enqueue_next_page(integration_id, page_token, page.next_page,
              { 'updated_at_gte' => window_start, 'walk_started_at' => walk_started_at })
          end
        rescue ::Ai::Compliance::Anthropic::Client::RateLimitedError
          # The request budget is shared across the Claude organization, so this says
          # nothing about the integration and does not count as a failure.
          raise
        rescue ::Ai::Compliance::Anthropic::Client::TransientError => e
          # Not counted, or a long outage would disable every integration. The error is still
          # saved so owners can see the sync is failing.
          integration.record_sync_outage!(e.message)
          raise
        rescue ::Ai::Compliance::Anthropic::Client::InvalidApiKeyError => e
          disable(integration, :invalid_key, e)
        rescue ::Ai::Compliance::Anthropic::Client::LocalSessionsUnavailableError => e
          disable(integration, :local_sessions_unavailable, e)
        rescue ::Ai::Compliance::Anthropic::Client::Error => e
          raise unless integration.record_sync_failure!(e.message)

          log_disable(integration, :repeated_failures, e)
        end

        private

        # @note Starts from the last completed walk so periods missed by failed walks are re-read.
        #   Re-reading is safe: a known session is returned, not recorded again.
        def walk_start(integration)
          default_start = WINDOW.ago
          return default_start unless integration.last_successful_sync_at

          (integration.last_successful_sync_at - SYNC_OVERLAP).clamp(MAX_LOOKBACK.ago, default_start)
        end

        def disable(integration, reason, error)
          log_disable(integration, reason, error) if integration.disable_by_sync!(reason, error.message)
        end

        def log_disable(integration, reason, error)
          log_extra_metadata_on_done(:disabled_reason, reason)

          ::Gitlab::AppJsonLogger.warn(
            build_structured_payload_labkit(
              ::Labkit::Fields::LOG_MESSAGE => 'Disabled Anthropic Compliance integration',
              :disabled_reason => reason,
              ::Labkit::Fields::GL_NAMESPACE_ID => integration.namespace_id,
              ::Labkit::Fields::ERROR_TYPE => error.class.name,
              :anthropic_request_id => error.request_id
            )
          )
        end

        def ingest(integration, sessions)
          resolver = ::Ai::Compliance::Anthropic::UserResolver.new(group: integration.namespace)
          counts = { sessions_recorded: 0, sessions_dropped: 0, sessions_skipped: 0, sessions_failed: 0 }

          ::Gitlab::InternalEvents.with_batched_redis_writes do
            sessions.each do |session_data|
              counts[ingest_session(integration, resolver, session_data)] += 1
            end
          end

          log_hash_metadata_on_done({ sessions_listed: sessions.size, **counts })
        end

        def ingest_session(integration, resolver, session_data)
          return :sessions_skipped unless session_data['product_surface'] == PRODUCT_SURFACE

          user = resolver.resolve(session_data)
          return :sessions_dropped unless user

          result = Sessions::CreateService.new(integration, user: user, session_data: session_data).execute

          if result.error?
            log_failed_session(integration, session_data, result)
            return :sessions_failed
          end

          enqueue_transcript_sync(integration, result.payload[:session], session_data)
          :sessions_recorded
        end

        def enqueue_transcript_sync(integration, governance_session, session_data)
          walk_state = ::Ai::Compliance::Anthropic::Session.find_for(governance_session)
          return unless TranscriptTaper.due?(walk_state: walk_state, last_message_at: session_data['updated_at'])

          SyncTranscriptWorker.perform_async(integration.id, governance_session.id)
        end

        def log_failed_session(integration, session_data, result)
          ::Gitlab::AppJsonLogger.warn(
            build_structured_payload_labkit(
              ::Labkit::Fields::LOG_MESSAGE => 'Failed to record Anthropic session',
              :failure_reason => result.reason,
              ::Labkit::Fields::GL_NAMESPACE_ID => integration.namespace_id,
              :anthropic_session_id => session_data['id']
            )
          )
        end

        def enqueue_next_page(integration_id, page_token, next_page, walk_params)
          if next_page == page_token
            raise ::Ai::Compliance::Anthropic::Client::RequestError,
              'Compliance API returned a page cursor that does not advance'
          end

          jid = self.class.perform_async(integration_id, next_page, walk_params)
          log_extra_metadata_on_done(:next_page_jid, jid)
        end
      end
    end
  end
end
