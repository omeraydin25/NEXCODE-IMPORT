# frozen_string_literal: true

module Vulnerabilities
  module Findings
    module FindingCustomRiskScores
      class BulkSetCustomRiskScoresService
        include Gitlab::Allowable
        include Gitlab::Utils::StrongMemoize

        BATCH_SIZE = 1000
        MAX_RISK_SCORE = 100.0

        SKIPPED_SENTINEL = Object.new.freeze

        ERRORS = {
          invalid_risk_score: "Invalid risk_score: %{value}. Expected a number from 0.0 to 100.0, or nil.",
          not_found: "Finding not found."
        }.freeze

        # @param project [Project]
        # @param current_user [User]
        # @param updates [Array<Hash>] `{ finding_uuid: String, risk_score: Numeric, nil }` entries.
        #   A `risk_score` from 0.0 to 100.0 is rounded to one decimal place and stored as 0.0-1.0.
        #   `nil` removes the score.
        # @note For a duplicate UUID the last valid entry wins. Invalid entries are skipped with an error.
        def initialize(project:, current_user:, updates:)
          @project = project
          @current_user = current_user
          @updates = updates
        end

        def execute
          authorize!

          errors = []
          normalized = normalized_updates(errors)

          totals = change_batches!(normalized, errors).each_with_object(
            { assigned: 0, removed: 0, skipped: normalized[:skipped_count] }
          ) do |(type, value), acc|
            next acc[:skipped] += value if type.equal?(SKIPPED_SENTINEL)

            acc[:assigned] += upsert_batch(value[:upserts])
            acc[:removed] += delete_batch(value[:deletes])
          end

          ServiceResponse.success(payload: totals.merge(errors: errors))
        end

        private

        attr_reader :project, :current_user, :updates

        def authorize!
          raise Gitlab::Access::AccessDeniedError unless
            project.is_a?(::Project) &&
              current_user.is_a?(::User) &&
              Feature.enabled?(:vulnerability_finding_set_custom_risk_scores_api, project) &&
              can?(current_user, :update_finding_custom_risk_score, project)
        end

        def normalized_updates(errors)
          return empty_updates_result if updates.blank?

          updates.each_with_object(empty_updates_result) do |update, acc|
            sent_uuid = update[:finding_uuid]
            # The uuid column accepts upper case, braced and unhyphenated UUIDs, so key by the
            # canonical form to match the UUIDs the lookup returns. Errors keep the sent form.
            uuid = Vulnerabilities::Finding.type_for_attribute(:uuid).cast(sent_uuid) || sent_uuid
            normalized = normalize_risk_score(update[:risk_score])

            if !update[:risk_score].nil? && normalized.nil?
              acc[:skipped_count] += 1
              next append_error(errors, sent_uuid, :invalid_risk_score, value: update[:risk_score].inspect)
            end

            acc[:risk_scores_by_uuid][uuid] = normalized
            acc[:sent_uuids][uuid] = sent_uuid
          end
        end

        def empty_updates_result
          { risk_scores_by_uuid: {}, sent_uuids: {}, skipped_count: 0 }
        end

        def normalize_risk_score(risk_score)
          return unless risk_score.is_a?(Numeric) && risk_score.real? && risk_score.finite?
          return unless risk_score.between?(0, MAX_RISK_SCORE)

          (risk_score.to_f.round(1) / MAX_RISK_SCORE).round(3)
        end

        def change_batches!(normalized, errors, &block)
          return to_enum(__method__, normalized, errors) unless block

          normalized[:risk_scores_by_uuid].keys.each_slice(BATCH_SIZE) do |uuid_batch|
            change_batch!(uuid_batch, normalized, errors, &block)
          rescue ActiveRecord::InvalidForeignKey
            # A finding was deleted after the lookup. The second lookup reports it as not found.
            change_batch!(uuid_batch, normalized, errors, &block)
          end
        end

        def change_batch!(uuid_batch, normalized, errors)
          findings = findings_by_uuids(uuid_batch)

          result = findings.each_with_object(upserts: [], deletes: []) do |finding, result|
            risk_score = normalized[:risk_scores_by_uuid][finding.uuid]

            next result[:deletes] << finding.id if risk_score.nil?

            result[:upserts] << build_upsert_row(finding.id, risk_score)
          end

          # Changes go first, so a batch whose upsert fails has reported nothing and can be retried.
          yield(nil, result) unless result[:upserts].empty? && result[:deletes].empty?

          missing = uuid_batch - findings.map(&:uuid)
          missing.each { |uuid| append_error(errors, normalized[:sent_uuids][uuid], :not_found) }
          yield(SKIPPED_SENTINEL, missing.size) unless missing.empty?
        end

        def findings_by_uuids(uuids)
          Vulnerabilities::Finding.by_projects(project.id).by_uuid(uuids).select(:id, :uuid)
        end

        def upsert_batch(batch)
          return 0 if batch.empty?

          table = Vulnerabilities::FindingCustomRiskScore.arel_table

          on_duplicate = Arel.sql(
            "#{table[:risk_score].name} = EXCLUDED.#{table[:risk_score].name}, " \
              "#{table[:updated_at].name} = EXCLUDED.#{table[:updated_at].name} " \
              "WHERE #{table.name}.#{table[:risk_score].name} IS DISTINCT FROM EXCLUDED.#{table[:risk_score].name}"
          )

          Vulnerabilities::FindingCustomRiskScore.upsert_all(
            batch,
            unique_by: :vulnerability_occurrence_id,
            on_duplicate: on_duplicate
          )

          batch.size
        end

        def delete_batch(batch)
          return 0 if batch.empty?

          Vulnerabilities::FindingCustomRiskScore.by_finding_ids(batch).delete_all
        end

        def build_upsert_row(finding_id, risk_score)
          {
            vulnerability_occurrence_id: finding_id,
            project_id: project.id,
            risk_score: risk_score,
            created_at: now,
            updated_at: now
          }
        end

        def append_error(errors, uuid, key, **vars)
          errors << {
            uuid: uuid,
            code: key,
            message: format(ERRORS[key], **vars)
          }
        end

        def now
          Time.current
        end
        strong_memoize_attr :now
      end
    end
  end
end
