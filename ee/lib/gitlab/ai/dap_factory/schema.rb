# frozen_string_literal: true

module Gitlab
  module Ai
    module DapFactory
      # Checks that the file can be read and declares a supported schema.
      module Schema
        CURRENT = 2
        # The rest of a schema 2 file is not validated yet.
        SUPPORTED = [CURRENT].freeze
        # The item stores the file as YAML, so the file has the item's YAML limit.
        MAX_BYTES = ::Ai::Catalog::ItemVersion::YAML_DEFINITION_SIZE_LIMIT
        # One byte over the limit lets a huge file be rejected without reading all of it.
        READ_LIMIT = MAX_BYTES + 1

        Loader = ::Gitlab::Config::Loader::Yaml

        class << self
          def validate(content)
            Result.new(configuration: nil, errors: errors(content.to_s), warnings: [])
          end

          private

          def errors(content)
            return [too_large_error] if content.bytesize > MAX_BYTES

            loader = Loader.new(content)
            return [error(nil, :empty, s_('DapSoftwareFactory|The file is empty.'))] if loader.blank?

            errors = schema_errors(loader.load_raw!['schema'])
            return errors if errors.any?

            aliases?(content) ? [aliases_error] : []
          rescue Loader::NotHashError
            [error(nil, :not_a_mapping, s_('DapSoftwareFactory|The file must be a mapping.'))]
          rescue Loader::DataTooLargeError
            [error(nil, :too_large, s_('DapSoftwareFactory|The file has too much content to be read.'))]
          rescue ::Gitlab::Config::Loader::FormatError => e
            [error(nil, :invalid_yaml, format(s_('DapSoftwareFactory|The file is not valid YAML: %{problem}.'),
              problem: e.message.delete_prefix('(<unknown>): ')))]
          end

          # @note An alias can make the parsed file much larger than the file, so it is refused, like in catalog flows.
          def aliases?(content)
            YAML.safe_load(content, permitted_classes: [Symbol], permitted_symbols: [])
            false
          rescue Psych::AliasesNotEnabled
            true
          end

          def schema_errors(schema)
            if schema.nil? || schema == 1
              return [error('schema', :schema_required,
                s_('DapSoftwareFactory|Add `schema: 2` to the file. Other schema versions are not supported.'))]
            end

            unless schema.is_a?(Integer) && schema > 0
              return [error('schema', :invalid_schema,
                s_('DapSoftwareFactory|Set `schema` to a whole number, such as `2`.'))]
            end

            return [] if SUPPORTED.include?(schema)

            [error('schema', :unsupported_schema,
              format(s_('DapSoftwareFactory|`schema: %{schema}` is not supported. Use `schema: 2`.'), schema: schema))]
          end

          def aliases_error
            error(nil, :aliases, s_('DapSoftwareFactory|The file must not use YAML aliases.'))
          end

          def too_large_error
            error(nil, :too_large, format(s_('DapSoftwareFactory|The file must be %{size} or smaller.'),
              size: ActiveSupport::NumberHelper.number_to_human_size(MAX_BYTES)))
          end

          def error(path, code, message)
            Message.new(path: path, code: code, message: message)
          end
        end
      end
    end
  end
end
