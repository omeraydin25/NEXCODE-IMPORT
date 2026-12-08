# frozen_string_literal: true

module Security
  module ScanProfiles
    class Configuration
      module CiTags
        SCHEMA = JSONSchemer.schema(
          Rails.root.join('ee/app/validators/json_schemas/security_profile_runner_tags.json')
        )

        LIMIT = SCHEMA.value['maxItems']
        MAX_LENGTH = SCHEMA.value.dig('items', 'maxLength')
        # Translated when the error is raised.
        TOO_MANY_MESSAGE = -> do
          ns_('ScanProfiles|A scan can have at most %{count} runner tag',
            'ScanProfiles|A scan can have at most %{count} runner tags', LIMIT)
        end
        UNSUPPORTED_MESSAGE = N_(
          'ScanProfiles|Runner tag "%{value}" cannot be blank, contain a comma, or contain a CI/CD variable reference'
        )

        def self.build(config)
          tags = config.to_h.deep_symbolize_keys[:runner_tags]
          return unless tags.is_a?(Array)

          tags.select { |tag| safe_tag?(tag) }.presence
        end

        def self.safe_tag?(tag)
          tag.is_a?(String) && tag.present? && tag.length <= MAX_LENGTH &&
            tag.exclude?(',') && !ExpandVariables.possible_var_reference?(tag)
        end
      end
    end
  end
end
