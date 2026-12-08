# frozen_string_literal: true

module Ai
  module Catalog
    module SoftwareFactories
      class AuditEventMessageService < Items::BaseAuditEventMessageService
        private

        def item_type
          'software_factory'
        end

        def expected_schema_version
          # Update this when Gitlab::Ai::DapFactory::ProjectConfiguration::V2::Parser::ITEM_SCHEMA_VERSION changes
          1
        end

        def create_messages
          ["Created a new #{visibility_label} #{item_type_label}", version_message(item.latest_version)]
        end

        def build_change_descriptions
          %w[name description].filter_map { |attribute| "Changed #{attribute}" if changes.key?(attribute) }
        end

        # @note Publish saves the item twice, which resets previous_changes, so it passes the changes it read first.
        def update_visibility_change
          changes['visibility']
        end

        # @note Publish only sends an update event when it released a new version.
        def version_created_or_released?
          true
        end

        def changes
          params[:changes] || {}
        end
      end
    end
  end
end
