# frozen_string_literal: true

module Govern
  module PolicyPlatform
    # A policy as PolicyService returns it. rules, actions, policy_scope and
    # violation_details are the JSON-shaped hashes the editor and the engine use.
    class Policy < Data.define(
      :name, :display_name, :description, :owner_namespace_id, :trigger_key, :mode, :lifecycle_state, :rules,
      :actions, :policy_scope, :scope_rego, :scope_dimensions, :policy_rego, :violation_details, :version, :etag,
      :create_time, :update_time, :delete_time
    )
      # Also the paths an update mask accepts.
      WRITABLE_ATTRIBUTES = %i[
        display_name description owner_namespace_id trigger_key mode lifecycle_state rules actions policy_scope
        scope_rego
      ].freeze

      MODE_PREFIX = 'MODE_'
      LIFECYCLE_STATE_PREFIX = 'LIFECYCLE_STATE_'

      def self.from_message(message)
        new(
          name: message.name,
          display_name: message.display_name,
          description: message.description.presence,
          owner_namespace_id: (message.owner_namespace_id if message.has_owner_namespace_id?),
          trigger_key: message.trigger_key,
          mode: Protobuf.wire(message.mode, MODE_PREFIX),
          lifecycle_state: Protobuf.wire(message.lifecycle_state, LIFECYCLE_STATE_PREFIX),
          rules: message.rules.map { |rule| Rule.from_message(rule) },
          actions: message.actions.map { |action| Action.from_message(action) },
          policy_scope: PolicyScope.from_message(message.policy_scope),
          scope_rego: message.scope_rego.presence,
          scope_dimensions: message.scope_dimensions.to_a,
          policy_rego: message.policy_rego.presence,
          violation_details: message.violation_details.map { |detail| ViolationDetail.from_message(detail) },
          version: message.version,
          etag: message.etag,
          create_time: Protobuf.time(message.create_time),
          update_time: Protobuf.time(message.update_time),
          delete_time: Protobuf.time(message.delete_time)
        )
      end

      # @note A nil attribute value leaves the field unset.
      # @raise [ValidationError] for an attribute outside WRITABLE_ATTRIBUTES, or a rule,
      #   action, policy scope or enum value the message cannot carry
      def self.to_message(attributes)
        attributes = attributes.to_h.symbolize_keys
        unknown = attributes.keys - WRITABLE_ATTRIBUTES
        raise ValidationError, "Unknown policy attributes: #{unknown.join(', ')}" if unknown.any?

        fields = attributes.compact.to_h { |key, value| [key, wire_value(key, value)] }.compact

        ::Gitlab::PolicyPlatform::V1::Policy.new(**fields)
      rescue RangeError, TypeError => e
        # protobuf refuses an unknown enum symbol, a mistyped field or an out-of-range integer here.
        raise ValidationError, e.message
      end

      # @note The UUID that ends the resource name, which GitLab's URLs and APIs use as the policy ID.
      def id
        name.split('/').last
      end

      def mode_enforce?
        mode == Vocabulary::MODE_ENFORCE
      end

      def mode_warn?
        mode == Vocabulary::MODE_WARN
      end

      def self.wire_value(key, value)
        case key
        when :rules then list(value, key).map { |rule| Rule.to_message(rule) }
        when :actions then list(value, key).map { |action| Action.to_message(action) }
        when :policy_scope then PolicyScope.to_message(value)
        when :mode then Protobuf.enum(value, MODE_PREFIX)
        when :lifecycle_state then Protobuf.enum(value, LIFECYCLE_STATE_PREFIX)
        else value
        end
      end
      private_class_method :wire_value

      def self.list(value, key)
        raise ValidationError, "#{key} must be a list" unless value.is_a?(Array)

        value
      end
      private_class_method :list
    end
  end
end
