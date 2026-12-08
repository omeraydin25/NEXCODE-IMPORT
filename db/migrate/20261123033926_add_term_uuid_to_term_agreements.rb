# frozen_string_literal: true

class AddTermUuidToTermAgreements < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  def change
    add_column :term_agreements, :term_uuid, :uuid
  end
end
