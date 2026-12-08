# frozen_string_literal: true

module Gitlab
  module BackgroundMigration
    # Gives every user whose users.accepted_term_id is set an accepted term_agreements row
    # for that term, so terms acceptance can be read from term_agreements alone.
    # users and term_agreements cannot be joined across their gitlab_schemas, so each
    # sub-batch reads them separately.
    class BackfillTermAgreementsFromAcceptedTermId < BatchedMigrationJob
      cursor :id

      operation_name :backfill_term_agreements_from_accepted_term_id
      feature_category :system_access

      tables_to_check_for_vacuum :term_agreements

      class TermAgreement < ::ApplicationRecord
        self.table_name = 'term_agreements'
      end

      class Term < ::ApplicationRecord
        self.table_name = 'application_setting_terms'
      end

      def perform
        each_sub_batch do |sub_batch|
          read_at = Time.current
          accepted_term_ids = sub_batch.pluck(:id, :accepted_term_id).select { |_id, term_id| term_id }.to_h
          next if accepted_term_ids.empty?

          accepted = accepted_agreements(accepted_term_ids)
          missing = accepted_term_ids.reject { |user_id, term_id| accepted.include?([user_id, term_id]) }
          next if missing.empty?

          # users.accepted_term_id has no foreign key, so it can point at a deleted term.
          term_uuids = Term.where(id: missing.values.uniq).pluck(:id, :uuid).to_h
          missing.select! { |_user_id, term_id| term_uuids.key?(term_id) }
          next if missing.empty?

          upsert_accepted_agreements(missing, term_uuids, read_at)
        end
      end

      private

      def accepted_agreements(accepted_term_ids)
        TermAgreement
          .where(user_id: accepted_term_ids.keys, term_id: accepted_term_ids.values.uniq, accepted: true)
          .pluck(:user_id, :term_id)
          .to_set
      end

      def upsert_accepted_agreements(accepted_term_ids, term_uuids, read_at)
        now = Time.current
        # BackfillTermAgreementsTermUuid stops at the maximum id when it was queued, so it misses
        # rows inserted here afterwards.
        rows = accepted_term_ids.map do |user_id, term_id|
          {
            user_id: user_id, term_id: term_id, term_uuid: term_uuids[term_id], accepted: true,
            created_at: now, updated_at: now
          }
        end

        # RespondToTermsService saves a decline before clearing the column, so a declined row here means the
        # column was not cleared. The column counts as accepted today, so accepting the row keeps that result.
        # A row updated after users was read is a response still in progress, so it is left alone.
        TermAgreement.upsert_all(
          rows,
          unique_by: [:user_id, :term_id],
          on_duplicate: Arel.sql(
            'accepted = TRUE, updated_at = EXCLUDED.updated_at ' \
              "WHERE term_agreements.updated_at < #{TermAgreement.connection.quote(read_at)}"
          ),
          returning: false
        )
      end
    end
  end
end
