# frozen_string_literal: true

module RuboCop
  module Cop
    module Gitlab
      # Flags a scalar value for the `exception` key in a log call.
      #
      # Elasticsearch maps `json.exception` as an object. It drops a log line
      # that has a string, number, or symbol in that field.
      #
      # @example
      #
      #   # bad
      #   Gitlab::AppLogger.error(message: 'Failed', exception: e.class.name)
      #   logger.warn(message: 'Failed', exception: e.message)
      #
      #   # good
      #   Gitlab::AppLogger.error(message: 'Failed', Labkit::Fields::ERROR_TYPE => e.class.name)
      #   logger.warn(message: 'Failed', Labkit::Fields::ERROR_MESSAGE => e.message)
      #   Gitlab::ErrorTracking.track_exception(e)
      #
      class LogExceptionKey < ::RuboCop::Cop::Base
        MSG = 'Do not log a scalar value for the `exception` key. ' \
          'Elasticsearch maps `exception` as an object and drops the log line. ' \
          'Use `Labkit::Fields::ERROR_TYPE` and `Labkit::Fields::ERROR_MESSAGE`, or `Gitlab::ErrorTracking`. ' \
          'https://docs.gitlab.com/development/logging/#exception-handling'

        LOG_METHODS = %i[
          debug info warn error fatal unknown
          log_debug log_info log_warn log_error
          build_structured_payload
        ].to_set.freeze

        SCALAR_METHODS = %i[message full_message name to_s inspect class].to_set.freeze

        # @!method exception_key?(node)
        def_node_matcher :exception_key?, <<~PATTERN
          {(sym :exception) (str "exception")}
        PATTERN

        def on_pair(node)
          return unless exception_key?(node.key)

          call = node.parent.parent
          return unless log_call?(call)
          return unless scalar?(node.value) || exception_object?(node.value, call)

          add_offense(node)
        end

        private

        def scalar?(value)
          return true if value.type?(:str, :dstr, :sym, :int, :float)

          value.call_type? && SCALAR_METHODS.include?(value.method_name)
        end

        def exception_object?(value, call)
          !call.receiver.nil? && value.type?(:lvar, :ivar)
        end

        def log_call?(node)
          return false unless node&.call_type?
          return false unless LOG_METHODS.include?(node.method_name)

          receiver = node.receiver
          return true if receiver.nil?

          receiver.source.match?(/logger/i)
        end
      end
    end
  end
end
