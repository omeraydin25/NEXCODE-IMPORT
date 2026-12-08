# frozen_string_literal: true

module API
  module Helpers
    module SidekiqConcurrencyLimitsHelpers
      def concurrency_limit_worker
        worker = ::Gitlab::SidekiqConfig.workers_without_default.find { |entry| entry.klass.name == params[:worker_class] }
        not_found!('Sidekiq worker') unless worker

        worker.klass
      end

      def concurrency_limit_service(worker)
        ::Gitlab::SidekiqMiddleware::ConcurrencyLimit::ConcurrencyLimitService.new(worker.name)
      end

      # @note :source is for console inspection and is not part of the response contract that
      #   {Entities::SidekiqConcurrencyLimit} exposes.
      # @see Gitlab::SidekiqMiddleware::ConcurrencyLimit::LimitManager#status
      def concurrency_limit_status(worker, service)
        service.status.except(:source).merge(
          worker_class: worker.name,
          running_jobs: service.concurrent_worker_count,
          deferred_jobs: service.queue_size
        )
      end

      # @note Shares the concurrency_limit_override* fields with
      #   {Gitlab::SidekiqLogging::ConcurrencyLimitLogger#override_log}, so one query finds both log lines.
      def log_concurrency_limit_override(worker, action, previous, current)
        Gitlab::AppLogger.info(
          Labkit::Fields::CLASS_NAME => 'API::Admin::Sidekiq',
          Labkit::Fields::LOG_MESSAGE => 'Sidekiq concurrency limit override changed',
          Labkit::Fields::GL_USER_ID => current_user.id,
          worker_class: worker.name,
          concurrency_limit_override_action: action,
          concurrency_limit_override: current[:limit],
          concurrency_limit_override_ttl: current[:ttl],
          previous_concurrency_limit_override: previous[:limit],
          previous_concurrency_limit_override_ttl: previous[:ttl]
        )
      end
    end
  end
end
