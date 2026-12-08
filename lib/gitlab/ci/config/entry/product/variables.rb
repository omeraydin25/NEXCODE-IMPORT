# frozen_string_literal: true

module Gitlab
  module Ci
    class Config
      module Entry
        ##
        # Entry that represents variables for parallel matrix builds.
        #
        module Product
          class Variables < ::Gitlab::Config::Entry::Node
            include ::Gitlab::Config::Entry::Validatable

            validations do
              validates :config, variables: { array_values: true, allow_hash_values: true }
              validates :config, length: {
                minimum: 1,
                too_short: 'requires at least %{count} items'
              }

              validate do
                next unless config.is_a?(Hash)

                aliased_values = config.values.flatten(1).grep(Hash)
                next if aliased_values.empty?

                if ::Gitlab::Ci::Config::FeatureFlags.enabled?(:ci_parallel_matrix_value_alias)
                  aliased_values
                    .flat_map { |element| MatrixValue.new(element.symbolize_keys).errors }
                    .uniq
                    .each { |message| errors.add(:config, message) }
                else
                  errors.add(:config, 'matrix value aliases are not supported')
                end
              end
            end

            def self.default(**)
              {}
            end

            def value
              @config
                .to_h { |key, value| [key.to_s, normalize_matrix_values(value)] }
            end

            private

            def normalize_matrix_values(value)
              values = value.is_a?(Array) ? value : [value]

              values.map { |element| normalize_matrix_value(element) }
            end

            def normalize_matrix_value(element)
              return element.to_s unless element.is_a?(Hash)

              MatrixValue.new(element.symbolize_keys).value
            end
          end
        end
      end
    end
  end
end
