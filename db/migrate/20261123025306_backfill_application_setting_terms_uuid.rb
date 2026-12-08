# frozen_string_literal: true

# Regular rather than post-deployment on purpose: later code reads the latest
# terms as the highest UUID, and an upgrade can defer post-deployment migrations.
# The column default gave existing rows UUIDs in no particular order, so every
# row is reassigned a UUIDv7 in id order. Old code never reads the column.
class BackfillApplicationSettingTermsUuid < Gitlab::Database::Migration[2.4]
  restrict_gitlab_migration gitlab_schema: :gitlab_main_cell_setting

  milestone '19.7'

  class Term < MigrationRecord
    self.table_name = 'application_setting_terms'
  end

  def up
    Term.reset_column_information

    terms = Term.order(:id).select(:id, :uuid).to_a
    return if terms.empty?

    # Older than every UUID the default has generated, including for rows that
    # old code inserts while this runs, so those still sort as the newest terms.
    timestamp_ms = terms.map { |term| timestamp_ms(term.uuid) }.min - 1
    uuids = Array.new(terms.size) { uuid_v7_at(timestamp_ms) }.sort

    terms.zip(uuids).each { |term, uuid| term.update_column(:uuid, uuid) }
  end

  def down
    # no-op
  end

  private

  def timestamp_ms(uuid)
    uuid.delete('-')[0, 12].to_i(16)
  end

  def uuid_v7_at(timestamp_ms)
    hex = format('%012x', timestamp_ms)

    "#{hex[0, 8]}-#{hex[8, 4]}#{Gitlab::Utils.uuid_v7[13..]}"
  end
end
