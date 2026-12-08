# frozen_string_literal: true

module Gitlab
  module Ai
    module DapFactory
      class ProjectConfiguration
        module Parsers
          ALL = [V2::Parser].freeze

          class << self
            def parse(content)
              result = Schema.validate(content)
              return result unless result.valid?

              data = ::Gitlab::Config::Loader::Yaml.new(content.to_s).load_raw!
              for_schema(data['schema']).parse(content.to_s, data)
            end

            def load(item_version)
              for_item_version(item_version.schema_version)&.load(item_version.definition)
            end

            def for_schema(schema)
              ALL.find { |parser| parser::SCHEMA == schema } || raise(ArgumentError, "no parser for schema #{schema}")
            end

            def for_item_version(schema_version)
              ALL.find { |parser| parser::ITEM_SCHEMA_VERSION == schema_version }
            end
          end
        end
      end
    end
  end
end
