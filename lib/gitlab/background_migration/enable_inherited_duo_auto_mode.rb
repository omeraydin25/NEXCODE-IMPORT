# frozen_string_literal: true

module Gitlab
  module BackgroundMigration
    # Moves namespace_settings `false` to NULL (inherit) and the namespaces' project_settings `false` to `true`.
    # Keeps locks, `true`, anything under a `true` or locked ancestor, and changes made after `cutoff`.
    # See QueueEnableInheritedDuoAutoMode and https://gitlab.com/gitlab-org/gitlab/-/work_items/639780.
    class EnableInheritedDuoAutoMode < BatchedMigrationJob
      operation_name :enable_inherited_duo_auto_mode
      feature_category :duo_agent_platform
      tables_to_check_for_vacuum :namespace_settings, :project_settings

      job_arguments :cutoff

      PROJECTS_BATCH_SIZE = 100

      # Saves this close to creation under a group reset here came from the create flow, so those projects still move.
      CREATION_GRACE_PERIOD = '1 hour'

      # An admin who changes the instance after the upgrade has already rewritten every row. Do not undo that.
      INSTANCE_ON_BY_DEFAULT_SQL = <<~SQL.squish
        EXISTS (
          SELECT 1 FROM application_settings
          WHERE id = (SELECT MAX(id) FROM application_settings)
            AND duo_auto_mode_enabled = TRUE
            AND lock_duo_auto_mode_enabled = FALSE
        )
      SQL

      def perform
        each_sub_batch do |sub_batch|
          namespace_ids = sub_batch.where.not(type: 'Project').pluck(:id)
          next if namespace_ids.empty?

          reset_namespace_ids = reset_namespace_settings(namespace_ids)
          enable_project_settings(namespace_ids, reset_namespace_ids)
        end
      end

      private

      def reset_namespace_settings(namespace_ids)
        connection.execute(<<~SQL).map { |row| row['namespace_id'].to_i }
          UPDATE namespace_settings
          SET duo_auto_mode_enabled = NULL
          FROM namespaces
          WHERE namespace_settings.namespace_id IN (#{namespace_ids.join(',')})
            AND namespaces.id = namespace_settings.namespace_id
            AND namespace_settings.duo_auto_mode_enabled = FALSE
            AND namespace_settings.lock_duo_auto_mode_enabled = FALSE
            AND namespace_settings.updated_at < #{quoted_cutoff}
            AND #{INSTANCE_ON_BY_DEFAULT_SQL}
            AND NOT EXISTS (
              SELECT 1
              FROM namespace_settings AS ancestor
              WHERE ancestor.namespace_id = ANY(namespaces.traversal_ids)
                AND ancestor.namespace_id <> namespace_settings.namespace_id
                AND #{explicit_value_sql('ancestor')}
            )
          RETURNING namespace_settings.namespace_id
        SQL
      end

      def enable_project_settings(namespace_ids, reset_namespace_ids)
        projects = define_batchable_model(:projects, connection: connection).where(namespace_id: namespace_ids)

        projects.each_batch(of: PROJECTS_BATCH_SIZE) do |project_batch|
          connection.execute(<<~SQL)
            WITH project_ids AS MATERIALIZED (
              #{project_batch.select(:id).limit(PROJECTS_BATCH_SIZE).to_sql}
            )
            UPDATE project_settings
            SET duo_auto_mode_enabled = TRUE
            FROM projects
            INNER JOIN namespaces ON namespaces.id = projects.namespace_id
            WHERE project_settings.project_id IN (SELECT id FROM project_ids)
              AND projects.id = project_settings.project_id
              AND project_settings.duo_auto_mode_enabled = FALSE
              AND #{unchanged_since_cutoff_sql(reset_namespace_ids)}
              AND #{INSTANCE_ON_BY_DEFAULT_SQL}
              AND NOT EXISTS (
                SELECT 1
                FROM namespace_settings AS ancestor
                WHERE ancestor.namespace_id = ANY(namespaces.traversal_ids)
                  AND #{explicit_value_sql('ancestor')}
              )
          SQL
        end
      end

      def unchanged_since_cutoff_sql(reset_namespace_ids)
        unchanged = "project_settings.updated_at < #{quoted_cutoff}"
        return unchanged if reset_namespace_ids.empty?

        <<~SQL.squish
          (
            #{unchanged}
            OR (
              projects.namespace_id IN (#{reset_namespace_ids.join(',')})
              AND project_settings.updated_at <= project_settings.created_at + INTERVAL '#{CREATION_GRACE_PERIOD}'
            )
          )
        SQL
      end

      def explicit_value_sql(table)
        <<~SQL.squish
          (
            #{table}.duo_auto_mode_enabled IS TRUE
            OR #{table}.lock_duo_auto_mode_enabled IS TRUE
            OR (#{table}.duo_auto_mode_enabled IS NOT NULL AND #{table}.updated_at >= #{quoted_cutoff})
          )
        SQL
      end

      def quoted_cutoff
        connection.quote(cutoff)
      end
    end
  end
end
