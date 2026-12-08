# frozen_string_literal: true

module RuboCop
  module Cop
    module RSpec
      # Flags a REST API request spec that checks pagination headers, so it tests
      # a list endpoint, but never counts queries.
      #
      # Inside a route block such as `describe 'GET /path'`, the query count must be
      # in a block with the same description. A count in another route block, such
      # as `describe 'POST /path'`, covers only that route. A count outside any
      # route block covers the whole file.
      #
      # https://gitlab.com/gitlab-org/gitlab/-/work_items/636330
      #
      # @example
      #
      #   # bad
      #   describe 'GET /projects/:id/labels' do
      #     it 'returns the labels' do
      #       get api("/projects/#{project.id}/labels", user)
      #
      #       expect(response).to include_pagination_headers
      #     end
      #   end
      #
      #   describe 'GET /projects/:id/milestones' do
      #     it_behaves_like 'a REST list endpoint without N+1 queries' do
      #       # ...
      #     end
      #   end
      #
      #   # good
      #   describe 'GET /projects/:id/labels' do
      #     it_behaves_like 'a REST list endpoint without N+1 queries' do
      #       let(:api_request) { -> { get api("/projects/#{project.id}/labels", user) } }
      #       let(:add_record) { -> { create(:label, project: project) } }
      #     end
      #   end
      class ApiListQueryCount < RuboCop::Cop::Base
        MSG = 'This spec tests a list endpoint but never counts queries. ' \
          "Add `it_behaves_like 'a REST list endpoint without N+1 queries'`. " \
          'See https://docs.gitlab.com/development/api_styleguide/#verifying-with-tests'

        # The expect_* helpers come from ApiHelpers and check pagination headers.
        PAGINATION_MATCHERS = %i[
          include_pagination_headers include_limited_pagination_headers
          expect_paginated_array_response expect_paginated_array_response_contain_exactly
          expect_successful_response_with_paginated_array expect_empty_array_response
        ].to_set.freeze
        QUERY_COUNT_MATCHERS = %i[
          exceed_query_limit exceed_all_query_limit issue_same_number_of_queries_as match_query_count
        ].to_set.freeze
        SHARED_EXAMPLE_METHODS = %i[it_behaves_like it_should_behave_like include_examples].to_set.freeze
        ROUTE_DESCRIPTION = /\A(?:GET|POST|PUT|PATCH|DELETE|HEAD) /

        # @!method n_plus_one_shared_example?(node)
        def_node_matcher :n_plus_one_shared_example?, <<~PATTERN
          (send nil? SHARED_EXAMPLE_METHODS (str /N\\+1/i) ...)
        PATTERN

        # @!method query_recorder?(node)
        def_node_matcher :query_recorder?, <<~PATTERN
          (const {nil? (const {nil? cbase} :ActiveRecord)} :QueryRecorder)
        PATTERN

        # @!method example_group_description(node)
        def_node_matcher :example_group_description, <<~PATTERN
          (block (send {nil? (const {nil? cbase} :RSpec)} {:describe :context} ${str dstr} ...) ...)
        PATTERN

        def on_new_investigation
          root = processed_source.ast
          return unless root

          counted = root.each_node(:send, :const).select { |node| counts_queries?(node) }.map { |node| route_of(node) }
          return if counted.include?(nil) # a count outside any route block covers the file

          pagination_nodes = root.each_node(:send).select { |node| PAGINATION_MATCHERS.include?(node.method_name) }
          uncovered = pagination_nodes.group_by { |node| route_of(node) }.reject do |route, _nodes|
            route ? counted.include?(route) : counted.any?
          end

          uncovered.each_value { |nodes| add_offense(nodes.first) }
        end

        private

        def route_of(node)
          node.each_ancestor(:block).each do |block|
            description = example_group_description(block)
            next unless description

            text = description.str_type? ? description.value : description.source[1...-1]
            return text if text.match?(ROUTE_DESCRIPTION)
          end

          nil
        end

        def counts_queries?(node)
          return query_recorder?(node) if node.const_type?

          QUERY_COUNT_MATCHERS.include?(node.method_name) || n_plus_one_shared_example?(node)
        end
      end
    end
  end
end
