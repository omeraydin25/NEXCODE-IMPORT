# frozen_string_literal: true

module Ai
  module DuoWorkflows
    module MessageText
      class << self
        def matcher(term)
          normalized_term = term.to_s.strip
          return if normalized_term.empty?

          Regexp.new(Regexp.escape(normalized_term), Regexp::IGNORECASE)
        end

        def matches?(message, matcher)
          matcher.nil? || searchable_values(message).any? { |value| matcher.match?(value) }
        end

        private

        def searchable_values(message)
          tool_info = message.tool_info
          tool_info = {} unless tool_info.is_a?(Hash)

          [message.content, tool_info['name'], *argument_values(tool_info['args'])]
            .compact.map(&:to_s).reject(&:empty?)
        end

        def argument_values(args)
          case args
          when Hash then args.values.flat_map { |value| argument_values(value) }
          when Array then args.flat_map { |value| argument_values(value) }
          else [args]
          end
        end
      end
    end
  end
end
