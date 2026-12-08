# frozen_string_literal: true

module Gitlab
  module Sessions
    # When the current session expires, for both session expiry settings: a fixed
    # deadline measured from sign-in, or a sliding one measured from last activity.
    class Expiry
      class << self
        # last_write_at: the session's activity timestamp as of the end of this request; see
        # CacheStore::COMMITTED_LAST_WRITE_AT_KEY for why the caller passes it in.
        def expires_at(session, last_write_at:, user:)
          return expires_from_init_at(session) if Gitlab::Auth::SessionExpireFromInitEnforcer.enabled?
          return unless activity_expiry_reported?(user)

          expires_from_activity_at(last_write_at)
        end

        # Whether a deadline is reported for this user or this instance, so callers can skip
        # the work that feeds expires_at when it never will.
        def reported?(user)
          Gitlab::Auth::SessionExpireFromInitEnforcer.enabled? || activity_expiry_reported?(user)
        end

        private

        def activity_expiry_reported?(user)
          if Gitlab::Auth::Saml::Config.enabled?
            Feature.enabled?(:session_expire_modal_on_saml_instances, :instance)
          else
            Feature.enabled?(:session_expire_modal_on_inactivity, user)
          end
        end

        def expires_from_activity_at(last_write_at)
          last_write_at.to_i + session_lifetime if last_write_at
        end

        # Reads the live setting through the enforcer, so the reported deadline matches what
        # signs the user out.
        def expires_from_init_at(session)
          expires_at = Gitlab::Auth::SessionExpireFromInitEnforcer.session_expires_at(session)

          expires_at if expires_at.to_i > 0
        end

        # The boot-cached delay the Redis session TTL is built from (not the live setting),
        # so the reported deadline matches the real expiry even before a settings change
        # takes effect on restart.
        def session_lifetime
          Settings.gitlab['session_expire_delay'] * 60
        end
      end
    end
  end
end
