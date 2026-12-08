# frozen_string_literal: true

module Gitlab
  module Ci
    class Config
      module Entry
        module Product
          ##
          # Entry that represents a `{ value:, alias: }` element of a
          # parallel matrix variable.
          #
          class MatrixValue < ::Gitlab::Config::Entry::Node
            include ::Gitlab::Config::Entry::Validatable
            include ::Gitlab::Config::Entry::Attributable

            ALLOWED_KEYS = %i[value alias].freeze

            attributes :value, :alias, prefix: :config

            validations do
              validates :config, type: Hash, allowed_keys: ALLOWED_KEYS, required_keys: ALLOWED_KEYS
              validates :config_value, alphanumeric: true, if: :has_config_value?
              validates :config_alias, alphanumeric: true, presence: true, if: :has_config_alias?
            end

            def value
              { value: config_value.to_s, alias: config_alias.to_s }
            end
          end
        end
      end
    end
  end
end
