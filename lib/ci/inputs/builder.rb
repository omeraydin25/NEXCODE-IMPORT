# frozen_string_literal: true

module Ci
  module Inputs
    class Builder
      include Gitlab::Utils::StrongMemoize

      CIRCULAR_DEPENDENCY_ERROR = 'circular dependency detected between inputs'

      TYPES = [
        ArrayInput,
        BooleanInput,
        NumberInput,
        StringInput
      ].freeze

      def self.input_types
        TYPES.map(&:type_name)
      end

      # @param specs [Hash] A hash containing inputs specifications from `spec:inputs` config header
      # @param interpolate_defaults [Boolean] Whether a default can reference other inputs (`spec:inputs` only)
      def initialize(specs, interpolate_defaults: false)
        @inputs = []
        @errors = []
        @interpolate_defaults = interpolate_defaults

        return unless valid_specs?(specs)

        build_inputs!(specs.to_h)
      end

      def all_inputs
        @inputs
      end

      def input_names
        all_inputs.map(&:name)
      end

      def errors
        @errors + all_inputs.flat_map(&:errors)
      end

      def validate_input_params!(params)
        resolve_inputs(params) do |input, context|
          input.validate_param!(params[input.name], context)
        end
      end

      def to_params(params)
        resolve_inputs(params)
      end

      private

      def resolve_inputs(params)
        inputs = ordered_inputs
        # Resolving the defaults of a cycle only adds errors on top of the cycle error.
        return input_names.index_with(nil) unless inputs

        inputs.each_with_object({}) do |input, resolved_inputs|
          context = params.merge(resolved_inputs)
          yield(input, context) if block_given?
          resolved_inputs[input.name] = input.actual_value(params[input.name], context)
        end
      end

      # @return [Array<BaseInput>, nil] nil when the inputs depend on each other in a cycle
      def ordered_inputs
        return all_inputs unless @interpolate_defaults

        # Dependencies are strings, but input names may be symbols.
        inputs_by_name = all_inputs.index_by { |input| input.name.to_s }
        graph = inputs_by_name.transform_values { |input| input.dependencies & inputs_by_name.keys }

        return all_inputs if graph.each_value.all?(&:empty?)

        # rubocop:disable CodeReuse/ActiveRecord -- not an ActiveRecord object
        Gitlab::Ci::YamlProcessor::Dag.order(graph).map { |name| inputs_by_name[name] }
        # rubocop:enable CodeReuse/ActiveRecord
      rescue TSort::Cyclic => e
        # A cycle leaves the dependent defaults unresolvable, so record the error rather than raising.
        @errors.push("#{CIRCULAR_DEPENDENCY_ERROR}: #{e.message}")
        nil
      end
      strong_memoize_attr :ordered_inputs

      def build_inputs!(specs)
        specs.each do |input_name, spec|
          input_type = TYPES.find { |klass| klass.matches?(spec) }

          unless input_type
            @errors.push(
              "unknown input specification for `#{input_name}` (valid types: #{self.class.input_types.join(', ')})")
            next
          end

          @inputs << input_type.new(name: input_name, spec: spec)
        end
      end

      def valid_specs?(specs)
        return true if specs.respond_to?(:to_h)

        @errors.push(
          format(s_(
            "Pipelines|Invalid input specification: expected a hash-like object, got %{class_name}"),
            class_name: specs.class.name
          ))

        false
      end
    end
  end
end
