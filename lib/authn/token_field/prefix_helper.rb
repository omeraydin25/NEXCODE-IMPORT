# frozen_string_literal: true

module Authn
  module TokenField
    class PrefixHelper
      # 'gl' was the instance_token_prefix default until 2025-05-11 and is still
      # persisted on instances that saved settings then. Treat it as unset so we
      # never prepend "gl-", even before ResetLegacyInstanceTokenPrefix runs.
      LEGACY_DEFAULT_PREFIX = 'gl'

      INSTANCE_PREFIX_PATTERN = /[a-zA-Z0-9]+/

      # Matches `prefix` with an optional instance prefix in front. It matches the instance prefix by its shape
      # (validated as alphanumeric) rather than its current value, so tokens stay readable after it changes.
      def self.optional_instance_prefix_pattern(prefix)
        /\A(?:#{INSTANCE_PREFIX_PATTERN.source}-)?#{Regexp.escape(prefix)}/
      end

      # @note A token keeps the instance prefix it was created with, so any well-formed one is accepted. The current
      #   one is matched exactly because values saved before the format validation was tightened can contain hyphens.
      # @param token [String]
      # @param prefix [String] the token type prefix, for example `glcbt-`
      # @return [String, nil] the matched prefix, including any instance prefix
      def self.matched_prefix(token, prefix)
        current_prefix = prepend_instance_prefix(prefix)
        return current_prefix if token.start_with?(current_prefix)

        token[optional_instance_prefix_pattern(prefix)]
      end

      def self.prepend_instance_prefix(prefix)
        configured_prefix = instance_prefix
        return prefix if configured_prefix.blank?

        "#{configured_prefix}-#{prefix}"
      end

      def self.instance_prefix
        # This is an admin setting, so we should go with :instance
        # https://docs.gitlab.com/ee/development/feature_flags/#instance-actor
        return '' unless Feature.enabled?(:custom_prefix_for_all_token_types, :instance)

        prefix = Gitlab::CurrentSettings.current_application_settings.instance_token_prefix
        return '' if prefix == LEGACY_DEFAULT_PREFIX

        prefix
      end
    end
  end
end
