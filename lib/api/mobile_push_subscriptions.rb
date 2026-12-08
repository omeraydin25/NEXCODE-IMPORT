# frozen_string_literal: true

module API
  class MobilePushSubscriptions < ::API::Base
    BADGE_NOTE = 'Every notification carries the user\'s pending to-do count as the app badge. When a change to ' \
      'that count creates no to-do item (marking to-do items as done or restoring them, snoozing them, or ' \
      'deleting their target), a badge-only notification with no alert text and no sound is sent a few seconds ' \
      'later. One badge-only notification is sent per user and change window. Badge-only notifications were ' \
      'introduced in GitLab 19.6 and are behind a feature flag named `mobile_push_badge_sync`, disabled by ' \
      'default. This endpoint is behind a feature flag named `mobile_push_registration_api`, disabled by default. '

    feature_category :mobile
    urgency :low

    before do
      authenticate!
      not_found! unless Feature.enabled?(:mobile_push_registration_api, current_user)
    end

    resource :user do
      desc 'Register a mobile device for push notifications' do
        detail 'Idempotently registers the calling user\'s device token for APNs push notifications. ' \
          'Re-registering an existing token refreshes its attributes; a token previously owned by ' \
          'another user is reassigned to the calling user. Re-registering also refreshes the `last_seen_at` ' \
          'timestamp, so clients re-register on every application start. When the token is already registered, ' \
          'attributes omitted from the request keep their stored values. Each user can register up to 20 ' \
          'devices. Subscriptions not seen for 90 days are removed automatically. ' \
          "#{BADGE_NOTE}This feature was introduced in GitLab 19.3."
        success Entities::MobilePushSubscription
        failure [[400, 'Bad Request'], [401, 'Unauthorized'], [404, 'Not Found']]
        tags %w[mobile_push_subscriptions]
      end
      params do
        requires :device_token, type: String, desc: 'The hexadecimal APNs device token'
        # `platform` and `payload_mode` declare no `default:` on purpose: Grape
        # fills defaults into `params`, so `declared_params(include_missing:
        # false)` would carry them into every re-registration and reset a
        # stored value (for example `id_only` back to `full`). The column
        # defaults own the initial values instead. `apns_environment` keeps its
        # default because it is part of the lookup identity, not an attribute.
        optional :platform, type: String, values: %w[ios macos],
          desc: 'The device platform. New registrations default to `ios`.'
        optional :apns_environment, type: String, values: %w[production sandbox], default: 'production',
          desc: 'The APNs environment the token was issued for'
        optional :bundle_id, type: String, desc: 'The application bundle identifier'
        optional :device_name, type: String, desc: 'A human-readable device name'
        optional :app_version, type: String, desc: 'The installed application version'
        optional :locale, type: String, desc: 'The device locale'
        optional :payload_mode, type: String, values: %w[full id_only],
          desc: 'Whether notifications carry the full content or only identifiers. `full` sends notification ' \
            'content in the push payload. `id_only` sends only record identifiers. New registrations default to ' \
            '`full`.'
        optional :content_key, type: String,
          desc: 'A base64-encoded 32-byte key the device minted; with it, notification content is ' \
            'sent AES-256-GCM encrypted for the app\'s notification extension and the alert is generic. Send it ' \
            'only when the response reports `content_key` as `missing`.'
      end
      route_setting :authorization, permissions: :create_mobile_push_subscription, boundary_type: :user
      post 'push_subscriptions' do
        attributes = declared_params(include_missing: false)
        # The public param keeps the platform's own name (`bundle_id`); the
        # column is `bundle_identifier` because `*_id` columns are reserved
        # for foreign keys by the schema conventions.
        attributes[:bundle_identifier] = attributes.delete(:bundle_id) if attributes.key?(:bundle_id)

        result = ::Notifications::MobileDevicePushSubscriptions::RegisterService.new(
          user: current_user,
          device_token: attributes.delete(:device_token),
          apns_environment: attributes.delete(:apns_environment),
          attributes: attributes
        ).execute

        # The service reports failures through the subscription's validation
        # errors, e.g. a reassignment blocked by the per-user subscription cap.
        render_validation_error!(result.payload[:subscription]) if result.error?

        present result.payload[:subscription], with: Entities::MobilePushSubscription
      end

      desc 'Unregister a mobile device from push notifications' do
        detail 'Deletes every push subscription for the given device token, including subscriptions that ' \
          'other users registered. For example, call this endpoint when a user signs out. If a previous ' \
          'user\'s sign-out request did not reach GitLab, this call also stops that user\'s notifications on the ' \
          'device. The token is passed in the request body so it does not appear in access logs. Returns ' \
          '`404 Not Found` when no subscription exists for the token. ' \
          "#{BADGE_NOTE}This feature was introduced in GitLab 19.3."
        success code: 204
        failure [[400, 'Bad Request'], [401, 'Unauthorized'], [404, 'Not Found']]
        tags %w[mobile_push_subscriptions]
      end
      params do
        requires :device_token, type: String, desc: 'The hexadecimal APNs device token'
      end
      # Removing a row another user registered is within this permission:
      # holding the device token is the authority, the same trust that lets the
      # register route above reassign another user's row to the caller.
      route_setting :authorization, permissions: :delete_mobile_push_subscription, boundary_type: :user
      # The token rides in the request body rather than the URL path: path
      # segments land in `api_json.log` and proxy access logs in cleartext,
      # while body parameters are masked by `filter_parameters` (`/token$/i`),
      # consistent with the registration request and with the column being
      # encrypted at rest.
      delete 'push_subscriptions' do
        result = ::Notifications::MobileDevicePushSubscriptions::UnregisterService.new(
          user: current_user,
          device_token: params[:device_token]
        ).execute

        not_found!('MobileDevicePushSubscription') if result.error?

        no_content!
      end
    end
  end
end
