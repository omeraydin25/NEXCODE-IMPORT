# frozen_string_literal: true

module Govern
  module PolicyPlatform
    # Maps a rule between the editor's `{ 'type' => ..., 'value' => ... }` hash
    # and the typed `Rule` message.
    module Rule
      SETTING_VALUE_FIELDS = {
        TrueClass => :bool_value, FalseClass => :bool_value, Integer => :int_value, String => :string_value
      }.freeze
      SETTING_KEYS = %w[setting value].freeze

      class << self
        # @raise [ValidationError] for a rule the message cannot carry
        def to_message(rule)
          raise ValidationError, 'Rule must be an object' unless rule.is_a?(Hash)

          rule = rule.deep_stringify_keys

          case rule['type']
          when Vocabulary::Rules::SETTING_VALIDATION
            ::Gitlab::PolicyPlatform::V1::Rule.new(setting_validation: setting_validation(rule['value']))
          when Vocabulary::Rules::CUSTOM
            raise ValidationError, 'A custom rule value must be a string' unless rule['value'].is_a?(String)

            ::Gitlab::PolicyPlatform::V1::Rule.new(custom: rule['value'])
          else
            raise ValidationError, "Rule type #{rule['type'].inspect} is not supported by policy-platform"
          end
        end

        def from_message(message)
          case message.kind
          when :setting_validation
            setting = message.setting_validation
            # A value type newer than these stubs decodes as unset, and fails closed like an unknown kind.
            raise EngineError, 'policy-platform returned a setting rule without a value' unless setting.value

            value = { 'setting' => setting.setting, 'value' => setting[setting.value.to_s] }

            { 'type' => Vocabulary::Rules::SETTING_VALIDATION, 'value' => value }
          when :custom
            { 'type' => Vocabulary::Rules::CUSTOM, 'value' => message.custom }
          else
            # A kind newer than these stubs decodes as no kind. Dropping the rule would change
            # what the policy matches, so the whole read fails closed instead.
            raise EngineError, 'policy-platform returned a rule without a kind'
          end
        end

        private

        def setting_validation(value)
          raise ValidationError, 'A setting_validation rule value must be an object' unless value.is_a?(Hash)

          unknown_keys = value.keys - SETTING_KEYS
          raise ValidationError, "A setting value has unknown keys: #{unknown_keys.join(', ')}" if unknown_keys.any?

          setting = value['setting']
          raise ValidationError, 'A setting must be a non-blank string' unless setting.is_a?(String) && setting.present?

          field = SETTING_VALUE_FIELDS[value['value'].class]
          raise ValidationError, "Unsupported setting value: #{value['value'].inspect}" unless field

          ::Gitlab::PolicyPlatform::V1::SettingValidation.new(setting: setting, field => value['value'])
        end
      end
    end
  end
end
