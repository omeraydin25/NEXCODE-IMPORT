# frozen_string_literal: true

module Gitlab
  module Usage
    module Metrics
      module Instrumentations
        # Reports whether the default collation of the main database, or a collation one of
        # its indexes uses, records a different version than the operating system library now
        # provides, the condition that can leave text indexes corrupted after an OS upgrade.
        class CollationVersionMismatchMetric < GenericMetric
          value do
            connection = ::Gitlab::Database.database_base_models[::Gitlab::Database::MAIN_DATABASE_NAME].connection

            # pg_collation_actual_version reports the library of the server that runs the
            # query, and a replica can run a different one than the server GitLab writes to.
            ::Gitlab::Database::LoadBalancing::SessionMap
              .current(connection.load_balancer)
              .use_primary do
                connection.select_all(::Gitlab::Database::CollationChecker::COLLATION_VERSION_MISMATCH_QUERY).any?
              end
          end
        end
      end
    end
  end
end
