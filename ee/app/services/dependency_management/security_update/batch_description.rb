# frozen_string_literal: true

module DependencyManagement
  module SecurityUpdate
    # Renders a batch merge request's description from plain structs.
    module BatchDescription
      NUMERIC_VERSION = /\A\d+(\.\d+)*\z/

      def self.render(lockfile_path:, rows:, updated_files:)
        ApplicationController.render(
          template: 'dependency_management/security_update/merge_request_batch_description',
          formats: :md,
          locals: {
            lockfile_path: lockfile_path, rows: rows, updated_files: updated_files,
            updated_names: rows.select(&:updated?).map(&:package)
          }
        )
      end

      Vulnerability = Struct.new(:severity, :url, keyword_init: true)
      ClosedEarlier = Struct.new(:version, :merge_request_reference, :closed_at, keyword_init: true)

      # The template escapes package, from, to and the updater's reason. Severity, url and merge_request_reference
      # get no Markdown escaping, so fill them from Rails records only.
      Row = Struct.new(:package, :from, :to, :vulnerabilities, :failure_reason, :failure_stage, :closed_earlier,
        keyword_init: true) do
        def updated?
          to.present? && failure_reason.blank?
        end

        # The closed-earlier sentence needs the earlier version, when it was closed and where.
        def reproposal?
          closed_earlier.present? && closed_earlier.version.present? && closed_earlier.closed_at.present? &&
            closed_earlier.merge_request_reference.present?
        end

        def update_type
          return unless to && NUMERIC_VERSION.match?(from.to_s) && NUMERIC_VERSION.match?(to.to_s)

          old_parts = from.split('.').map(&:to_i)
          new_parts = to.split('.').map(&:to_i)
          return 'major' if new_parts[0] != old_parts[0]
          return 'minor' if new_parts[1].to_i != old_parts[1].to_i

          'patch'
        end
      end
    end
  end
end
