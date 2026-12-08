# frozen_string_literal: true

module Govern
  module PolicyPlatform
    # Maps an action between the editor's
    # `{ 'type' => ..., 'value' => { 'message' => ..., 'roles' => [...] } }` hash
    # and the `Action` message.
    module Action
      VALUE_KEYS = %w[message roles].freeze

      class << self
        # @raise [ValidationError] for an action or an action value that is not an object, a type
        #   that is not a non-blank string, a value key the message cannot carry, a message that is
        #   not a string, or roles that are not a list of strings
        def to_message(action)
          raise ValidationError, 'Action must be an object' unless action.is_a?(Hash)

          action = action.deep_stringify_keys
          type = action['type']
          raise ValidationError, 'An action type must be a non-blank string' unless type.is_a?(String) && type.present?

          value = action['value'] || {}
          raise ValidationError, 'An action value must be an object' unless value.is_a?(Hash)

          # Dropping a key would save a different action than the one the author wrote.
          unknown_keys = value.keys - VALUE_KEYS
          raise ValidationError, "An action value has unknown keys: #{unknown_keys.join(', ')}" if unknown_keys.any?

          message = value['message']
          roles = value['roles']
          raise ValidationError, 'An action message must be a string' unless message.nil? || message.is_a?(String)
          raise ValidationError, 'Action roles must be a list of strings' unless roles.nil? || strings?(roles)

          ::Gitlab::PolicyPlatform::V1::Action.new(type: type, message: message.to_s, roles: roles.to_a)
        end

        def from_message(message)
          value = { 'message' => message.message.presence, 'roles' => message.roles.to_a.presence }.compact

          { 'type' => message.type, 'value' => value.presence }.compact
        end

        private

        def strings?(roles)
          roles.is_a?(Array) && roles.all?(String)
        end
      end
    end
  end
end
