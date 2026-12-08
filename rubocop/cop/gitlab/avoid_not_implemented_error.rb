# frozen_string_literal: true

module RuboCop
  module Cop
    module Gitlab
      # Flags methods whose whole body raises `NotImplementedError`.
      #
      # `NotImplementedError` is meant for features not available on the
      # current platform. Use `Gitlab::AbstractMethodError` for methods that
      # subclasses must implement.
      #
      # @example
      #
      #   # bad
      #   def execute
      #     raise NotImplementedError
      #   end
      #
      #   def execute
      #     raise NotImplementedError, "#{self.class} must implement #execute"
      #   end
      #
      #   # good
      #   def execute
      #     raise Gitlab::AbstractMethodError
      #   end
      #
      class AvoidNotImplementedError < RuboCop::Cop::Base
        MSG = 'Use `Gitlab::AbstractMethodError` instead of `NotImplementedError` for abstract methods. ' \
          'See https://docs.gitlab.com/development/reusing_abstractions/#abstract-methods-in-base-classes ' \
          'for more information.'

        RESTRICT_ON_SEND = %i[raise fail].freeze

        # @!method raise_not_implemented_error?(node)
        def_node_matcher :raise_not_implemented_error?, <<~PATTERN
          (send nil? {:raise :fail} {#not_implemented_error? (send #not_implemented_error? :new ...)} ...)
        PATTERN

        # @!method not_implemented_error?(node)
        def_node_matcher :not_implemented_error?, <<~PATTERN
          (const {nil? cbase} :NotImplementedError)
        PATTERN

        # rubocop:disable InternalAffairs/OnSendWithoutOnCSend -- `raise` and `fail` have no receiver
        def on_send(node)
          return unless raise_not_implemented_error?(node)
          return unless node.parent&.any_def_type? && node.parent.body.equal?(node)

          add_offense(node)
        end
        # rubocop:enable InternalAffairs/OnSendWithoutOnCSend
      end
    end
  end
end
