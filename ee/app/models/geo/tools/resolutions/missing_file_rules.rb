# frozen_string_literal: true

module Geo
  module Tools
    module Resolutions
      # Registry of per-type rules for DestroyReplicablesWithMissingFiles.
      #
      # A rule applies when it is enabled by default, or when its type_name (the replicable name,
      # for example `lfs_object`) or one of its option_names is in the TYPES the operator passed.
      module MissingFileRules
        def self.rule_classes
          [Upload, JobArtifact, PipelineArtifact]
        end

        # @return [Array<String>] every value TYPES accepts
        def self.type_names
          rule_classes.reject(&:enabled_by_default?).map(&:type_name) + rule_classes.flat_map(&:option_names)
        end

        # @return [Default, nil] the rule for a model, or nil when the model is not destroyable
        #   with the given opt-in types
        def self.for(model, types: [])
          rule_class = rule_class_for(model)
          return unless rule_class

          names = [rule_class.type_name, *rule_class.option_names]
          return unless rule_class.enabled_by_default? || types.intersect?(names)

          rule_class.new(types: types)
        end

        # @return [String, nil] the opt-in name that would make this model destroyable
        def self.type_name_for(model)
          rule_class = rule_class_for(model)

          rule_class.type_name unless rule_class.nil? || rule_class.enabled_by_default?
        end

        # @note Matched by ancestry, not name, so Geo::*Upload partition models stay destroyable.
        def self.rule_class_for(model)
          rule_classes.find { |klass| model <= klass.model }
        end
        private_class_method :rule_class_for
      end
    end
  end
end
