# frozen_string_literal: true

class LdapSyncWorker # rubocop:disable Scalability/IdempotentWorker
  include ApplicationWorker

  data_consistency :always

  include CronjobQueue # rubocop:disable Scalability/CronWorkerContext

  feature_category :system_access
  worker_has_external_dependencies!

  # rubocop: disable CodeReuse/ActiveRecord
  def perform
    return unless Gitlab::Auth::Ldap::Config.group_sync_enabled?

    Gitlab::AppLogger.info "Performing daily LDAP sync task."

    # A server that cannot be reached would fail the same way for each of its users, so the
    # remaining users of that provider are skipped, while users of other providers are still synced.
    unreachable_providers = Set.new

    User.ldap.find_each(batch_size: 100).each do |ldap_user|
      provider = ldap_user.ldap_identity.provider
      next if unreachable_providers.include?(provider)

      Gitlab::AppLogger.debug "Syncing user #{ldap_user.username}, #{ldap_user.email}"
      # Use the 'update_ldap_group_links_synchronously' option to avoid creating a ton
      # of new Sidekiq jobs all at once.
      Gitlab::Auth::Ldap::Access.allowed?(
        ldap_user,
        update_ldap_group_links_synchronously: true,
        raise_on_connection_failure: true
      )
    rescue Gitlab::Auth::Ldap::ConnectionFailedError
      unreachable_providers << provider
      Gitlab::AppLogger.warn(
        message: 'Skipping LDAP sync for the remaining users of an unreachable provider',
        provider: provider
      )
    rescue Gitlab::Auth::Ldap::LdapConnectionError
      # One failed search says nothing about the provider, so only this user is skipped.
      Gitlab::AppLogger.warn(
        message: 'Skipping LDAP sync for a user whose LDAP search failed',
        provider: provider,
        user_id: ldap_user.id
      )
    end
  end
  # rubocop: enable CodeReuse/ActiveRecord
end
