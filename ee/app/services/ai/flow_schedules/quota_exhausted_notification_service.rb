# frozen_string_literal: true

module Ai
  module FlowSchedules
    # Credits belong to the root namespace, so every schedule under it skips together. This emails each
    # owner and maintainer once per outage, however many projects or schedules skip.
    class QuotaExhaustedNotificationService
      # Also the backstop: if credits never come back, the outage id expires and everyone is emailed again.
      TTL = 30.days.to_i
      KEY_PREFIX = 'ai_flow_schedule:quota_exhausted'

      def initialize(project:)
        @project = project
      end

      def notify
        outage_id = current_outage_id
        project_key = "#{KEY_PREFIX}:#{outage_id}:project:#{project.id}"
        return unless claim(project_key)

        begin
          notify_recipients(outage_id)
        rescue StandardError
          release(project_key)
          raise
        end
      end

      def outage_ended
        with_redis { |redis| redis.del(outage_key) }
      end

      private

      attr_reader :project

      def notify_recipients(outage_id)
        notification_service.ai_flow_schedule_recipients(project).each do |user|
          user_key = "#{KEY_PREFIX}:#{outage_id}:user:#{user.id}"
          next unless claim(user_key)

          begin
            notification_service.ai_flow_schedule_quota_exhausted(project, user)
          rescue StandardError
            release(user_key)
            raise
          end
        end
      end

      # @note A new random id for each outage, so markers from an earlier outage never match a later one.
      def current_outage_id
        new_id = SecureRandom.uuid

        # SET NX GET needs Redis 7.0, and Redis 6.0 must keep working through 19.10.
        existing_id = with_redis do |redis|
          redis.get(outage_key) unless redis.set(outage_key, new_id, nx: true, ex: TTL)
        end

        existing_id || new_id
      end

      # @note Outside GitLab.com, Ai::UsageQuotaService checks credits for the whole instance.
      def outage_key
        scope = ::Gitlab::Saas.feature_available?(:gitlab_com_subscriptions) ? project.root_ancestor.id : 'instance'

        "#{KEY_PREFIX}:outage:#{scope}"
      end

      def claim(key)
        with_redis { |redis| redis.set(key, 1, nx: true, ex: TTL) }
      end

      def release(key)
        with_redis { |redis| redis.del(key) }
      end

      def with_redis
        ::Gitlab::Redis::SharedState.with { |redis| yield redis }
      end

      def notification_service
        @notification_service ||= NotificationService.new
      end
    end
  end
end
