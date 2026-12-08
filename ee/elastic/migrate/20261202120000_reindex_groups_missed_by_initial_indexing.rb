# frozen_string_literal: true

class ReindexGroupsMissedByInitialIndexing < Elastic::Migration
  include ::Search::Elastic::MigrationDatabaseBackfillHelper
  extend ::Gitlab::Utils::Override

  # Initial indexing didn't index groups before this migration, so instances that indexed earlier
  # have an empty groups index.
  skip_if -> { saas_with_es? }

  batched!
  batch_size 50_000
  throttle_delay 1.minute

  DOCUMENT_TYPE = Group

  def respect_limited_indexing?
    true
  end

  def item_to_preload
    []
  end

  override :preload_for_serialization
  def preload_for_serialization(groups)
    ::Namespaces::Preloaders::GroupRootAncestorPreloader.new(groups).execute
  end
end
