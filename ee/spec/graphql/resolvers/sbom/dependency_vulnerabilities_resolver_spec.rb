# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Resolvers::Sbom::DependencyVulnerabilitiesResolver, feature_category: :dependency_management do
  include GraphqlHelpers

  let_it_be(:project) { create(:project) }
  let_it_be(:user) { create(:user, developer_of: project) }

  let_it_be(:vulnerabilities_by_occurrence) do
    [5, 2, 0].to_h do |count|
      occurrence = create(:sbom_occurrence, project: project)
      vulnerabilities = create_list(:vulnerability, count, project: project).each do |vulnerability|
        create(:sbom_occurrences_vulnerability, occurrence: occurrence, vulnerability: vulnerability, project: project)
      end

      [occurrence, vulnerabilities.sort_by(&:id)]
    end
  end

  before do
    stub_licensed_features(dependency_scanning: true, security_dashboard: true)
  end

  def resolve_pages(args)
    batch_sync do
      vulnerabilities_by_occurrence.keys.map do |occurrence|
        resolve(described_class, obj: occurrence, args: args, ctx: { current_user: user },
          field_opts: { connection_extension: Gitlab::Graphql::Extensions::ExternallyPaginatedArrayExtension })
      end
    end
  end

  def page_of(connection)
    {
      nodes: connection.nodes,
      cursors: connection.nodes.map { |node| connection.cursor_for(node) },
      has_next_page: connection.has_next_page,
      has_previous_page: connection.has_previous_page
    }
  end

  def cursor_at(position)
    position && GitlabSchema.cursor_encoder.encode(position.to_s, nonce: true)
  end

  it 'returns the same pages and cursors as the array connection over every linked vulnerability' do
    combinations = [nil, 2].product([nil, 2], [nil, 0, 1, 3, 6], [nil, 0, 2, 4, 7])

    combinations.each do |first, last, after, before|
      args = { first: first, last: last, after: cursor_at(after), before: cursor_at(before) }.compact

      resolve_pages(args).zip(vulnerabilities_by_occurrence.values).each do |connection, vulnerabilities|
        array_connection = Gitlab::Graphql::Pagination::ArrayConnection.new(vulnerabilities,
          context: connection.context, max_page_size: GitlabSchema.default_max_page_size, **args)

        expect(page_of(connection)).to eq(page_of(array_connection)),
          "#{[first, last, after, before]} on #{vulnerabilities.size} vulnerabilities"
      end
    end
  end
end
