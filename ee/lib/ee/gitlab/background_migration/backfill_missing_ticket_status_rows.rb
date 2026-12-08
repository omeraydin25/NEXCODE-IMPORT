# frozen_string_literal: true

module EE
  module Gitlab
    module BackgroundMigration
      module BackfillMissingTicketStatusRows
        extend ActiveSupport::Concern
        extend ::Gitlab::Utils::Override

        TICKET_TYPE_ID = 9
        ISSUE_TYPE_ID = 1

        prepended do
          operation_name :backfill_missing_ticket_status_rows
        end

        # @note Like the read path, tickets without a lifecycle link of their own borrow the Issue lifecycle,
        #   then the namespace's first linked lifecycle.
        override :perform
        def perform
          each_sub_batch do |sub_batch|
            connection.execute(insert_missing_rows_sql(sub_batch))
          end
        end

        private

        def insert_missing_rows_sql(sub_batch)
          <<~SQL
            INSERT INTO work_item_current_statuses (work_item_id, namespace_id, custom_status_id, updated_at)
            SELECT issues.id,
                   issues.namespace_id,
                   CASE WHEN issues.state_id = 1 THEN lifecycles.default_open_status_id
                        WHEN issues.duplicated_to_id IS NOT NULL THEN lifecycles.default_duplicate_status_id
                        ELSE lifecycles.default_closed_status_id
                   END,
                   COALESCE(issues.created_at, NOW())
            FROM issues
            JOIN namespaces ON namespaces.id = issues.namespace_id
            LEFT JOIN work_item_type_custom_lifecycles AS ticket_lifecycles
              ON ticket_lifecycles.namespace_id = namespaces.traversal_ids[1]
             AND ticket_lifecycles.work_item_type_id = #{TICKET_TYPE_ID}
            LEFT JOIN work_item_type_custom_lifecycles AS issue_lifecycles
              ON issue_lifecycles.namespace_id = namespaces.traversal_ids[1]
             AND issue_lifecycles.work_item_type_id = #{ISSUE_TYPE_ID}
            LEFT JOIN LATERAL (
              SELECT first_link.lifecycle_id
              FROM work_item_type_custom_lifecycles AS first_link
              WHERE first_link.namespace_id = namespaces.traversal_ids[1]
              ORDER BY first_link.id
              LIMIT 1
            ) AS first_lifecycles ON TRUE
            JOIN work_item_custom_lifecycles AS lifecycles
              ON lifecycles.id = COALESCE(
                ticket_lifecycles.lifecycle_id, issue_lifecycles.lifecycle_id, first_lifecycles.lifecycle_id
              )
            LEFT JOIN work_item_current_statuses AS existing ON existing.work_item_id = issues.id
            WHERE issues.id IN (#{sub_batch.select(:id).to_sql})
              AND issues.work_item_type_id = #{TICKET_TYPE_ID}
              AND existing.id IS NULL
            ON CONFLICT (work_item_id) DO NOTHING
          SQL
        end
      end
    end
  end
end
