# frozen_string_literal: true

module Gitlab
  module Ci
    class Config
      module Entry
        ##
        # Entry that represents matrix style parallel builds.
        #
        module Product
          class Matrix < ::Gitlab::Config::Entry::Node
            include ::Gitlab::Utils::StrongMemoize
            include ::Gitlab::Config::Entry::Validatable
            include ::Gitlab::Config::Entry::Attributable

            DUPLICATE_JOB_NAMES_LIMIT = 3

            validations do
              validates :config, array_of_hashes: true

              validate on: :composed do
                limit = Entry::Product::Parallel::PARALLEL_LIMIT

                errors.add(:config, "generates too many jobs (maximum is #{limit})") if number_of_generated_jobs > limit
              end

              validate on: :composed do
                next if number_of_generated_jobs > Entry::Product::Parallel::PARALLEL_LIMIT
                next unless descendants.all?(&:valid?)
                next unless matrix_uses_value_alias?
                next if duplicate_job_name_labels.empty?

                errors.add(:config, "generates duplicate job names: #{duplicate_job_name_labels.join(', ')}")
              end
            end

            def compose!(deps = nil)
              super do
                @config.each_with_index do |variables, index|
                  @entries[index] = ::Gitlab::Config::Entry::Factory.new(Entry::Product::Variables)
                    .value(variables)
                    .with(parent: self, description: 'matrix variables definition.') # rubocop:disable CodeReuse/ActiveRecord
                    .create!
                end

                @entries.each_value do |entry|
                  entry.compose!(deps)
                end
              end
            end

            def value
              strong_memoize(:value) do
                @entries.values.map(&:value)
              end
            end

            def number_of_generated_jobs
              value.sum do |config|
                config.values.reduce(1) { |acc, values| acc * values.size }
              end
            end

            def matrix_uses_value_alias?
              value.any? { |vars| vars.values.flatten(1).any?(Hash) }
            end

            def duplicate_job_name_labels
              labels = ::Gitlab::Ci::Config::Normalizer::MatrixStrategy.expand(value).map do |vars|
                names = vars.values.map { |element| ::Gitlab::Ci::Config::Normalizer::MatrixValue.label(element) }

                "[#{names.join(', ')}]"
              end

              labels.tally.select { |_, count| count > 1 }.keys.first(DUPLICATE_JOB_NAMES_LIMIT)
            end
            strong_memoize_attr :duplicate_job_name_labels
          end
        end
      end
    end
  end
end
