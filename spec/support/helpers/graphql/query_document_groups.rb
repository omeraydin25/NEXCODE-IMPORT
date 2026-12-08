# frozen_string_literal: true

module Graphql
  # Groups the query documents from `Gitlab::Graphql::Queries.all` by feature directory, so a spec can check a
  # whole group in one example. With one example per document, RSpec's per-example overhead made up most of the run.
  module QueryDocumentGroups
    FEATURE_DIRECTORY = %r{\A(?:ee/)?app/(?:assets/javascripts|graphql/queries)/[^/]+}

    # @return [Hash{String => Hash{String => Gitlab::Graphql::Queries::Definition}}] relative paths by directory
    def self.by_feature_directory
      Gitlab::Graphql::Queries.all.each_with_object({}) do |definition, groups|
        path = Pathname.new(definition.file).relative_path_from(Rails.root).to_s
        directory = path[FEATURE_DIRECTORY] || File.dirname(path)

        (groups[directory] ||= {})[path] = definition
      end
    end

    # @note Use inside an `:aggregate_failures` example. An error raised for one query becomes a failure that names
    #   it, and the rest of the group is still checked.
    def self.each_query(definitions)
      definitions.each do |relative_path, definition|
        yield relative_path, definition
      rescue StandardError => e
        RSpec::Expectations.fail_with(
          "#{relative_path} raised #{e.class}: #{e.message}\n#{Array(e.backtrace).first(5).join("\n")}"
        )
      end
    end
  end
end
