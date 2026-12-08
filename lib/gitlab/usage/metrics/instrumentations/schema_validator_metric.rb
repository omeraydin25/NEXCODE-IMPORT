# frozen_string_literal: true

module Gitlab
  module Usage
    module Metrics
      module Instrumentations
        # Reports whether the schema validator named by the `validator` option finds
        # an inconsistency between the main database and db/structure.sql.
        #
        # Usage example
        #
        # instrumentation_class: SchemaValidatorMetric
        # options:
        #   validator: missing_indexes
        class SchemaValidatorMetric < GenericMetric
          include Gitlab::Database::ReplicaFallback

          VALIDATORS = Gitlab::Schema::Validation::Validators::Base.all_validators
            .index_by { |validator| validator.name.demodulize.underscore }
            .freeze

          RESULTS_KEY = :schema_validator_metric_results

          value do
            result = validator_results.fetch(validator)
            raise result if result.is_a?(StandardError)

            result.filter_map(&Gitlab::Database::SchemaValidation::InconsistencyFilter.new).any?
          end

          def initialize(metric_definition)
            super

            return if VALIDATORS.key?(options[:validator])

            raise ArgumentError, "option 'validator' must be one of: #{VALIDATORS.keys.join(', ')}"
          end

          private

          def validator
            VALIDATORS.fetch(options[:validator])
          end

          # @note The metrics of one Service Ping share one run of every validator, so db/structure.sql is parsed
          #   once. Without a request store, as in a Rake task, each metric runs only its own validator.
          def validator_results
            return run_validators([validator]) unless Gitlab::SafeRequestStore.active?

            Gitlab::SafeRequestStore.fetch(RESULTS_KEY) { run_validators(VALIDATORS.values) }
          end

          # @note Keeps each validator's error, so one failing validator reports the fallback only for its own
          #   metric.
          def run_validators(validators)
            with_replica_fallback(database_model) do
              structure_sql = Gitlab::Schema::Validation::Sources::StructureSql.new(Rails.root.join('db/structure.sql'))
              database = Gitlab::Schema::Validation::Sources::Database.new(database_model.connection)

              validators.index_with do |validator_class|
                validator_class.new(structure_sql, database).execute
              rescue StandardError => error
                error
              end
            end
          end

          def database_model
            Gitlab::Database.database_base_models[Gitlab::Database::MAIN_DATABASE_NAME]
          end
        end
      end
    end
  end
end
