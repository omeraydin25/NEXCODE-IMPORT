# frozen_string_literal: true

module Geo
  module Tools
    module Resolutions
      # Per-type behaviour for DestroyReplicablesWithMissingFiles. Each rule subclasses Default,
      # declares its `model` and `type_name` (the TYPES value an operator opts in with), and
      # overrides the hooks it needs.
      module MissingFileRules
        class Default
          # @return [String] the TYPES opt-in name
          def self.type_name
            raise Gitlab::AbstractMethodError
          end

          # @return [Class] the replicable model the rule applies to, including its subclasses
          def self.model
            raise Gitlab::AbstractMethodError
          end

          # @note whether the rule applies without the operator naming it in TYPES.
          def self.enabled_by_default?
            false
          end

          # @note Extra TYPES values that widen what the rule destroys.
          def self.option_names
            []
          end

          def initialize(types: [])
            @types = types
          end

          # @note Leaves the record in place when destroying the row does more harm than the missing file.
          def keep?(_record)
            false
          end

          # @return [Boolean] whether keep? can return true, so the dry run must check each record
          def keeps_records?
            false
          end

          # @return [Array<String>] Associations to eager-load per batch so describe does not N+1.
          def preload
            []
          end

          # @return [String] The dry-run line for one record. Opt-in rules add the project path.
          def describe(record)
            "#{record.class.name} ##{record.id}"
          end

          # @return [Hash] Extra dump payload beyond record.attributes. Redact secrets here.
          def dump_extras(_record)
            {}
          end

          # @return [Hash] the full dump line for the record
          def dump_line(record)
            { model: record.class.name, attributes: record.attributes }.merge(dump_extras(record))
          end

          # @note destroy!, not delete: the after_destroy hook creates the Geo deletion event.
          def destroy!(record)
            record.destroy!
          end

          private

          attr_reader :types

          # @return [String, nil] The owning project's full path, or nil if the project is gone
          def project_path(record)
            record.project&.full_path
          end
        end
      end
    end
  end
end
