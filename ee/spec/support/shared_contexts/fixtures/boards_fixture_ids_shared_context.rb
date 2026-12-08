# frozen_string_literal: true

# Parallel CI nodes each count ids from 1, so a board fixture could share an id with another domain's
# fixture and be overwritten in the Apollo cache of the MSW specs. Each board generator records its ids
# from its own block above the ids the other generators reach, and restores the sequences afterwards.
RSpec.shared_context 'with unique board fixture ids' do
  generators = Dir.glob('ee/spec/frontend/fixtures/boards*_integration.rb', base: Rails.root).sort
  generator_index = generators.index(metadata[:file_path].delete_prefix('./'))
  raise ArgumentError, "#{metadata[:file_path]} is not a board fixture generator" unless generator_index

  # Blocks stay under the 12M upper bound of the test partitions keyed by `project_id` or `namespace_id`.
  first_id = 10_000_000 + (generator_index * 100_000)
  raise ArgumentError, 'No id block left for another board fixture generator' if first_id + 100_000 > 12_000_000

  sequences = "pg_sequences WHERE max_value >= #{first_id + 100_000}"
  connections = -> { Gitlab::Database.database_base_models.values.map(&:connection).uniq(&:current_database) }
  saved_sequences = {}

  # Runs ahead of the generator's `let_it_be` records, which come after this include.
  before_all do
    connections.call.each do |connection|
      saved_sequences[connection] = connection.select_rows(
        "SELECT format('%I.%I', schemaname, sequencename), last_value, start_value FROM #{sequences}"
      )
      connection.execute(
        "SELECT setval(format('%I.%I', schemaname, sequencename), #{first_id}, false) FROM #{sequences}"
      )
    end
  end

  after(:all) do
    saved_sequences.each do |connection, saved|
      saved.each do |name, last_value, start_value|
        connection.execute("SELECT setval('#{name}', #{last_value || start_value}, #{!last_value.nil?})")
      end
    end
  end
end
