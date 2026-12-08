# frozen_string_literal: true

require "json"

module Gitlab
  module PolicyStore
    # The built-in AI tool call presets. Each entry ships as a single-rule policy whose
    # rule is the entry's ai_tool_call_control value. Rules created from an entry keep
    # its id, so an id must never change once shipped.
    module ToolCallCatalog
      DIRECTORY = File.expand_path("tool_call_catalog", __dir__)
      ACTIONS = Actions::TOOL_CALL_TRIGGER_ACTIONS
      KEYS = %w[id name description value action message enabled vectors].freeze

      class << self
        # @return [Array<Hash>] every entry, ordered by id
        # @raise [Gitlab::PolicyStore::ValidationError] if an entry is malformed or its
        #   value is not a valid ai_tool_call_control rule
        def all
          @all ||= Dir[File.join(DIRECTORY, "*.json")].map { |path| load_entry(path) }
            .sort_by { |entry| entry[:id] }.freeze
        end

        def find(id)
          all.find { |entry| entry[:id] == id }
        end

        private

        def load_entry(path)
          entry = JSON.parse(File.read(path))
          validate_entry!(entry, File.basename(path, ".json"))

          deep_freeze(KEYS.to_h { |key| [key.to_sym, entry[key]] })
        end

        def validate_entry!(entry, file_id)
          missing = KEYS - entry.keys
          invalid!(file_id, "is missing #{missing.join(', ')}") if missing.any?
          invalid!(file_id, "has unknown keys #{(entry.keys - KEYS).join(', ')}") if (entry.keys - KEYS).any?
          invalid!(file_id, "must be stored in a file named after its id") unless entry["id"] == file_id
          invalid!(file_id, "action must be one of #{ACTIONS.join(', ')}") unless ACTIONS.include?(entry["action"])
          invalid!(file_id, "enabled must be true or false") unless [true, false].include?(entry["enabled"])

          begin
            RuleTranspiler.new({ "type" => Rules::AI_TOOL_CALL_CONTROL, "value" => entry["value"] }).transpile
          rescue ValidationError => e
            invalid!(file_id, "has an invalid value: #{e.message}")
          end
        end

        def invalid!(file_id, message)
          raise ValidationError, "tool call catalog entry #{file_id} #{message}"
        end

        def deep_freeze(object)
          case object
          when Hash then object.each_value { |value| deep_freeze(value) }
          when Array then object.each { |value| deep_freeze(value) }
          end

          object.freeze
        end
      end
    end
  end
end
