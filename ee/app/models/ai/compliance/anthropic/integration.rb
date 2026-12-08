# frozen_string_literal: true

module Ai
  module Compliance
    module Anthropic
      class Integration < ApplicationRecord
        self.table_name = 'ai_compliance_anthropic_integrations'

        # At one walk every 6 hours, an integration is disabled after about a day of failures.
        MAX_CONSECUTIVE_FAILURES = 5
        LAST_ERROR_MAX_LENGTH = 1024

        # Set only when GitLab disables the integration itself. A nil value with
        # enabled false means the owner turned it off, or it was never on.
        enum :disabled_reason, {
          invalid_key: 0,
          local_sessions_unavailable: 1,
          repeated_failures: 2
        }, prefix: true

        encrypts :api_key

        belongs_to :namespace, class_name: '::Group', optional: false

        validates :api_key, presence: true, length: { maximum: 510 }
        validates :namespace_id, uniqueness: true
        validates :anthropic_organization_uuid, length: { maximum: 255 }
        validates :list_cursor, length: { maximum: 2048 }
        validates :last_error, length: { maximum: LAST_ERROR_MAX_LENGTH }

        validate :validate_root_namespace

        scope :enabled, -> { where(enabled: true) }
        scope :for_namespaces, ->(namespace_ids) { where(namespace_id: namespace_ids) }
        scope :including_namespace_route, -> { preload(namespace: :route) }

        # @param synced_at [Time, String] when the completed walk started
        def record_sync_success!(synced_at)
          update!(last_successful_sync_at: synced_at, consecutive_failure_count: 0, last_error: nil)
        end

        # @note Skips validations, so a failed write cannot replace the outage error being raised.
        def record_sync_outage!(error_message)
          update_column(:last_error, truncated_error(error_message))
        end

        # @note Skips validations, so an integration that became invalid still counts the failure, is still
        #   disabled at the threshold, and the sync error is not replaced by a validation error.
        # @return [Boolean] whether this failure disabled the integration
        def record_sync_failure!(error_message)
          disabled = with_lock_unless_stale do
            failures = consecutive_failure_count + 1
            attributes = {
              consecutive_failure_count: failures,
              last_error: truncated_error(error_message),
              updated_at: Time.current
            }

            if failures >= MAX_CONSECUTIVE_FAILURES
              attributes.merge!(enabled: false, disabled_reason: :repeated_failures)
            end

            update_columns(attributes)
            !enabled?
          end

          audit_sync_disable if disabled
          disabled
        end

        # @note Skips validations, so an integration that became invalid, for example after a group transfer,
        #   is still disabled.
        # @return [Boolean] whether this call disabled the integration
        def disable_by_sync!(reason, error_message)
          disabled = with_lock_unless_stale do
            update_columns(
              enabled: false,
              disabled_reason: reason,
              last_error: truncated_error(error_message),
              updated_at: Time.current
            )
          end

          audit_sync_disable if disabled
          disabled
        end

        private

        # @note Skips the write if an owner saved a new key since this record was loaded, so the old key's
        #   failure never lands on the new key, or if the integration is already off.
        def with_lock_unless_stale
          loaded_key = api_key

          with_lock do
            next false unless enabled? && api_key == loaded_key

            yield
          end
        end

        def truncated_error(error_message)
          error_message.truncate(LAST_ERROR_MAX_LENGTH)
        end

        def audit_sync_disable
          ::Gitlab::Audit::Auditor.audit(
            name: 'anthropic_compliance_integration_updated',
            author: ::Gitlab::Audit::UnauthenticatedAuthor.new(name: '(System)'),
            scope: namespace,
            target: namespace,
            message: "Disabled Anthropic Compliance integration (#{disabled_reason})"
          )
        end

        def validate_root_namespace
          return if namespace.nil? || namespace.root?

          errors.add(:namespace, 'must be a top-level group.')
        end
      end
    end
  end
end
