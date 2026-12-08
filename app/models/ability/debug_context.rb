# frozen_string_literal: true

class Ability # rubocop:disable Gitlab/BoundedContexts, Gitlab/NamespacedClass -- existing top-level model
  class DebugContext # rubocop:disable Gitlab/NamespacedClass -- Ability is the existing namespace
    Error = Class.new(StandardError)

    REQUEST_STORE_KEY = :ability_debug_context
    SETTINGS_KEY = :current_application_settings
    private_constant :REQUEST_STORE_KEY, :SETTINGS_KEY

    class << self
      # @note Only available in a Rails console. Contexts cannot be nested.
      # @param admin_mode_required [Boolean, nil] what `Gitlab::CurrentSettings.admin_mode` returns
      #   in the block, or `nil` to leave the setting alone
      # @param admin_mode [User, Array<User>, nil] the users in admin mode for `Ability.debug` calls
      #   in the block, and no one else. Defaults to no one when `admin_mode_required` is given.
      # @return [Object] the value of the block
      def run(admin_mode_required: nil, admin_mode: nil, &block)
        raise Error, 'Ability.debug_context is only available in a Rails console' unless
          ::Gitlab::Runtime.console?

        raise Error, 'Ability.debug_context cannot be nested' if current

        ::Gitlab::SafeRequestStore.ensure_request_store do
          new(admin_mode_required: admin_mode_required, admin_mode: admin_mode).activate(&block)
        end
      end

      # @return [Ability::DebugContext, nil] the context active in the current request store
      def current
        ::Gitlab::SafeRequestStore[REQUEST_STORE_KEY]
      end
    end

    # @param admin_mode_required [Boolean, nil] the simulated application setting
    # @param admin_mode [User, Array<User>, nil] the users in admin mode
    def initialize(admin_mode_required:, admin_mode:)
      @admin_mode_required = admin_mode_required
      @admin_mode_users = Array.wrap(admin_mode) unless admin_mode.nil?
      @admin_mode_users ||= [] unless admin_mode_required.nil?
    end

    # @return [Object] the value of the block
    def activate
      store = ::Gitlab::SafeRequestStore
      previous_settings = store[SETTINGS_KEY]
      had_settings = store.exist?(SETTINGS_KEY)

      begin
        store[REQUEST_STORE_KEY] = self
        override_settings unless admin_mode_required.nil?
        purge_caches

        yield
      ensure
        store.delete(REQUEST_STORE_KEY)
        had_settings ? store[SETTINGS_KEY] = previous_settings : store.delete(SETTINGS_KEY)
        purge_caches
      end
    end

    # @note A console treats every administrator as in admin mode, so the per-user admin mode
    #   cache entry is seeded to override that.
    # @param user [User, nil]
    # @return [void]
    def apply(user)
      return if admin_mode_users.nil? || !user.is_a?(::User)

      enabled = admin_mode_users.any? { |admin| admin.id == user.id }
      ::Gitlab::Auth::CurrentUserMode.cache_admin_mode_state(user.id, enabled)
      return if !user.can_access_admin_area? || ::Gitlab::Auth::CurrentUserMode.new(user).admin_mode? == enabled

      raise Error, 'Ability.debug_context could not override admin mode'
    end

    # @return [String] the context banner, or an empty string when no options were given
    def banner
      parts = []
      parts << "admin_mode_required=#{admin_mode_required ? 'on' : 'off'}" unless admin_mode_required.nil?
      parts << "admin_mode=#{debug_users}" if admin_mode_users

      return '' if parts.empty?

      "\n######## Ability debug context: #{parts.join(', ')} ########\n"
    end

    private

    attr_reader :admin_mode_required, :admin_mode_users

    # @note The copy is read-only, so the real cached settings are never changed or saved.
    # @return [void]
    def override_settings
      settings = ::Gitlab::CurrentSettings.current_application_settings.dup
      settings.admin_mode = admin_mode_required
      settings.readonly!

      ::Gitlab::SafeRequestStore[SETTINGS_KEY] = settings
      return if ::Gitlab::CurrentSettings.admin_mode == admin_mode_required

      raise Error, 'Ability.debug_context could not override the admin_mode setting'
    end

    # @return [void]
    def purge_caches
      ::Gitlab::SafeRequestStore.delete_if { |key| key.is_a?(String) && key.start_with?('/dp') }
      ::Gitlab::Auth::CurrentUserMode.uncache_admin_mode_state
    end

    # @return [String] the formatted admin mode user list
    def debug_users
      admin_mode_users.empty? ? 'none' : "[#{admin_mode_users.map { |user| "@#{user.username}" }.join(', ')}]"
    end
  end
end
