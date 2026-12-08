# frozen_string_literal: true

module Govern
  module PolicyPlatform
    # Maps a compiled violation detail to the hash
    # {Govern::PolicyEngine::ViolationDetails} reads.
    module ViolationDetail
      # @note The expected key is present only with a value: every reader of these
      #   hashes tests the key, and a nil expected value would read as "expected nil".
      def self.from_message(message)
        detail = { PolicyEngine::ViolationDetails::PATH_KEY => message.path }
        return detail if message.expected_json.blank?

        expected = Gitlab::Json::SafeParser.parse(message.expected_json)
        detail.merge(PolicyEngine::ViolationDetails::EXPECTED_KEY => expected)
      rescue JSON::ParserError => e
        raise EngineError, "policy-platform returned unreadable JSON: #{e.message}"
      end
    end
  end
end
