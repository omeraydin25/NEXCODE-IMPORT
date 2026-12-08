# frozen_string_literal: true

class AddUpstreamLastModifiedAtToMavenCacheRemoteEntries < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  def change
    add_column :virtual_registries_packages_maven_cache_remote_entries, :upstream_last_modified_at,
      :datetime_with_timezone
  end
end
