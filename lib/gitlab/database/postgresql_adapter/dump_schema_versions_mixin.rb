# frozen_string_literal: true

module Gitlab
  module Database
    module PostgresqlAdapter
      module DumpSchemaVersionsMixin
        extend ActiveSupport::Concern

        def dump_schema_versions # :nodoc:
          Gitlab::Database::SchemaMigrations.touch_all(self) if Gitlab.dev_or_test_env?

          nil
        end

        # Rails 8.1 renamed dump_schema_information to dump_schema_versions.
        # Remove this alias once Rails 8.0 is no longer supported:
        # https://gitlab.com/gitlab-org/gitlab/-/work_items/640670
        alias_method :dump_schema_information, :dump_schema_versions
      end
    end
  end
end
