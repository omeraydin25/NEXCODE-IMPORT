# frozen_string_literal: true

require "gitlab/glaz"

module Gitlab
  module PolicyStore
    # Parses a Rego program through the GLAZ engine before it is stored, so a program that
    # cannot be parsed is refused at save time with the parse error and its location.
    module RegoValidator
      extend self

      # Defensive cap. Engine messages are short today, but if a future release quotes
      # the source, this keeps the full program out of the response and logs.
      MAX_REPORTED_ERROR_BYTES = 1_000

      # The module all rules merge into. Every authored part of it already parsed on its own,
      # so a failure here is a defect in the merge, not something the caller can correct.
      MERGED_PROGRAM_FIELD = :policy_merged_program

      VIOLATION_DETAIL_KEYS = %i[path expected].freeze

      REGEX_CHECK_PROGRAM = <<~REGO
        package regex_check

        valid := regex.is_valid(input.pattern)
      REGO

      REGEX_CHECK_QUERY = "data.regex_check.valid"

      # Rust's regex caps a compiled regex at 100 KB and Regorus raises this instead of
      # answering false, failing the whole evaluation. Unicode classes such as `\w{3}` reach it.
      REGEX_SIZE_LIMIT_ERROR = "compiled regex exceeded size limit"

      private_constant :REGEX_CHECK_PROGRAM, :REGEX_CHECK_QUERY, :REGEX_SIZE_LIMIT_ERROR

      # What the engine read from a program: its violation details, and the `violation` rules whose
      # details it could not read, each `{ message:, location:, path: }` with `path` nil unless constant.
      Checked = Data.define(:violation_details, :detail_issues)

      # @param field [String, Symbol] what the program is, for the error message
      # @param program [String] Rego source
      # @param trigger [String, nil] the policy's trigger, whose context schema the engine checks the
      #   program's violation details against
      # @raise [Gitlab::PolicyStore::ValidationError] if an authored program does not parse, or its
      #   violation details do not fit the trigger's schema
      # @raise [Gitlab::PolicyStore::EngineError] if the engine faults, or the merged module is refused
      # @return [Array<Hash>] the program's violation details as `{ path:, expected: }` entries,
      #   without `expected` when the program names no value for the path
      def validate!(field, program, trigger: nil)
        check!(field, program, trigger: trigger).violation_details
      end

      # Like validate!, but also returns the details the engine could not read, which never make a
      # program invalid on their own.
      #
      # @return [Checked]
      def check!(field, program, trigger: nil)
        result = engine.validate(policy_rego: program, trigger: trigger)
        raise PolicyStore::EngineError, "#{field} could not be validated" unless result.is_a?(Hash)

        if result[:valid]
          return Checked.new(
            violation_details: violation_details(result[:violation_details]),
            detail_issues: detail_issues(result[:detail_issues])
          )
        end

        errors = result[:errors]
        errors = [] unless errors.is_a?(Array)
        detail = reported_errors(errors)
        raise PolicyStore::EngineError, "#{field} could not be validated" if detail.empty?

        raise invalid_program_error(field), "#{field} is invalid: #{detail}"
      rescue EncodingError
        raise invalid_program_error(field), "#{field} must be valid UTF-8"
      rescue PolicyStore::Error
        raise
      rescue StandardError
        raise PolicyStore::EngineError, "#{field} could not be validated"
      end

      # Each pattern is checked on its own, because one over the size limit fails the whole evaluation.
      #
      # @param patterns [Array<String>] regular expressions, as a rule passes them to `regex.match`
      # @raise [Gitlab::PolicyStore::EngineError] if the engine faults
      # @return [Hash{String => Symbol}] the patterns the engine's regex functions cannot compile, in order,
      #   each mapped to :too_large when its compiled form is over the engine's size limit, else :unsupported
      def unsupported_regexes(patterns)
        patterns.each_with_object({}) do |pattern, unsupported|
          refusal = regex_refusal(pattern)
          unsupported[pattern] = refusal if refusal
        end
      rescue PolicyStore::Error
        raise
      rescue StandardError
        raise PolicyStore::EngineError, "patterns could not be validated"
      end

      private

      def regex_refusal(pattern)
        result = engine.debug_evaluate(
          policy_rego: REGEX_CHECK_PROGRAM, context: { pattern: pattern }, query: REGEX_CHECK_QUERY
        )
        raise PolicyStore::EngineError, "patterns could not be validated" unless result.is_a?(Hash)
        return :too_large if result[:error].to_s.include?(REGEX_SIZE_LIMIT_ERROR)

        valid = result[:result] if result[:error].nil?
        raise PolicyStore::EngineError, "patterns could not be validated" unless [true, false].include?(valid)

        valid ? nil : :unsupported
      end

      # Stored under a schema that allows only these keys and no null, so anything else is dropped.
      def violation_details(details)
        Array(details).map { |detail| detail.slice(*VIOLATION_DETAIL_KEYS).compact }
      end

      def detail_issues(issues)
        Array(issues).map do |issue|
          path = issue[:path].to_s

          {
            message: truncated(issue[:message].to_s, MAX_REPORTED_ERROR_BYTES),
            location: issue[:location].to_s.strip,
            path: path.empty? ? nil : path
          }
        end
      end

      def engine
        ::Gitlab::Glaz.govern_policy_engine
      end

      def invalid_program_error(field)
        field.to_sym == MERGED_PROGRAM_FIELD ? PolicyStore::EngineError : PolicyStore::ValidationError
      end

      def reported_errors(errors)
        errors.map do |error|
          message = truncated(error[:message].to_s, MAX_REPORTED_ERROR_BYTES)
          location = error[:location].to_s.strip

          location.empty? ? message : "#{message} (at #{location})"
        end.join("; ")
      end

      def truncated(text, limit)
        return text if text.bytesize <= limit

        "#{text.byteslice(0, limit).scrub('')}..."
      end
    end
  end
end
