# frozen_string_literal: true

module RuboCop
  module Cop
    module API
      # Checks that a route which paginates declares `is_array true` in its desc block,
      # so the OpenAPI spec documents the response as a list.
      #
      # A route paginates when its own params block uses a pagination helper,
      # or its body calls a method whose name contains `paginate`. Autocorrect
      # runs only when the body passes that call straight to `present`.
      #
      # The cop does not follow named params sets or helpers: a route that uses
      # `:collection_params` and paginates inside `present_projects` is not checked.
      #
      # A route that returns an object wrapping the list is not a list: disable
      # the cop inline with the reason.
      #
      # @example
      #
      #   # bad
      #   desc 'List things' do
      #     success code: 200, model: Entities::Thing
      #   end
      #   params do
      #     use :pagination
      #   end
      #   get 'things' do
      #     present paginate(things), with: Entities::Thing
      #   end
      #
      #   # good
      #   desc 'List things' do
      #     success code: 200, model: Entities::Thing
      #     is_array true
      #   end
      #   params do
      #     use :pagination
      #   end
      #   get 'things' do
      #     present paginate(things), with: Entities::Thing
      #   end
      class PaginatedEndpointIsArray < RuboCop::Cop::Base
        extend AutoCorrector

        MSG = 'Routes that paginate must declare `is_array true` in their desc block. ' \
          'https://docs.gitlab.com/development/api_styleguide/#defining-endpoint-success'

        HTTP_METHODS = %i[get post put patch delete].to_set.freeze

        # @!method uses_pagination_helper?(node)
        def_node_search :uses_pagination_helper?, <<~PATTERN
          (send nil? :use (sym #pagination_helper?) ...)
        PATTERN

        # @!method calls_paginate?(node)
        def_node_search :calls_paginate?, '(send _ #paginate_method? ...)'

        # @!method presents_paginate?(node)
        def_node_search :presents_paginate?, '(send nil? :present (send _ #paginate_method? ...) ...)'

        # @!method declares_is_array?(node)
        def_node_search :declares_is_array?, <<~PATTERN
          {(send nil? :is_array true) (pair (sym :is_array) true)}
        PATTERN

        # @!method success_call(node)
        def_node_search :success_call, '$(send nil? :success _)'

        def on_block(node)
          return unless route?(node)

          desc, params = preceding_desc_and_params(node)
          return unless desc
          return if declares_is_array?(desc)
          return unless paginates?(node, params)

          add_offense(node.send_node) do |corrector|
            autocorrect(corrector, node, desc)
          end
        end

        alias_method :on_numblock, :on_block
        alias_method :on_itblock, :on_block

        private

        def route?(node)
          node.receiver.nil? && HTTP_METHODS.include?(node.method_name)
        end

        def paginates?(route, params)
          return true if calls_paginate?(route)

          !params.nil? && uses_pagination_helper?(params)
        end

        def pagination_helper?(name)
          name.to_s.include?('pagination')
        end

        def paginate_method?(name)
          name.to_s.include?('paginate')
        end

        def preceding_desc_and_params(route)
          desc = nil
          params = nil

          route.left_siblings.grep(RuboCop::AST::BlockNode).reverse_each do |sibling|
            break if route?(sibling)

            params ||= sibling if sibling.method?(:params)

            next unless sibling.method?(:desc)

            desc = sibling
            # Grape also accepts the params block just before desc.
            before = sibling.left_sibling
            params ||= before if before&.block_type? && before.method?(:params)
            break
          end

          [desc, params]
        end

        def autocorrect(corrector, route, desc)
          return unless presents_paginate?(route)

          success = success_call(desc).first
          return unless success

          argument = success.first_argument

          if argument.hash_type?
            last_pair = argument.pairs.last
            corrector.insert_after(last_pair, ', is_array: true') if last_pair
          elsif argument.const_type?
            corrector.insert_after(success, "\n#{' ' * success.loc.column}is_array true")
          end
        end
      end
    end
  end
end
