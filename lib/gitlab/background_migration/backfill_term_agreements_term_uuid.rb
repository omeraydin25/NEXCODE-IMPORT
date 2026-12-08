# frozen_string_literal: true

module Gitlab
  module BackgroundMigration
    class BackfillTermAgreementsTermUuid < BatchedMigrationJob
      cursor :id

      operation_name :backfill_term_agreements_term_uuid
      feature_category :system_access

      def perform
        each_sub_batch do |sub_batch|
          connection.execute(<<~SQL)
            UPDATE term_agreements
            SET term_uuid = application_setting_terms.uuid
            FROM application_setting_terms
            WHERE application_setting_terms.id = term_agreements.term_id
              AND term_agreements.term_uuid IS NULL
              AND term_agreements.id IN (#{sub_batch.select(:id).to_sql})
          SQL
        end
      end
    end
  end
end
