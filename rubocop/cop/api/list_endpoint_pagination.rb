# frozen_string_literal: true

module RuboCop
  module Cop
    module API
      # Checks that a GET route which returns a list declares pagination params,
      # so the list cannot grow without limit.
      #
      # A route returns a list when its desc block declares `is_array true`.
      # It declares pagination when its own params block, or one in front of an
      # enclosing namespace, uses a pagination set: `:pagination`,
      # `:work_items_cursor_pagination_params`, a set named in `PaginationParams`,
      # or a set defined in the same file that uses one of them. A `per_page`
      # param declared by hand counts too when it sets a `values:` range,
      # because cursor-based keyset pagination does not cap `per_page` itself.
      #
      # A list with a known bound does not need pagination: disable the cop inline
      # and name the bound, for example `-- capped at MAX_THINGS (5)`.
      #
      # @example
      #
      #   # bad
      #   desc 'List things' do
      #     success Entities::Thing
      #     is_array true
      #   end
      #   get 'things' do
      #     present things, with: Entities::Thing
      #   end
      #
      #   # good
      #   desc 'List things' do
      #     success Entities::Thing
      #     is_array true
      #   end
      #   params do
      #     use :pagination
      #   end
      #   get 'things' do
      #     present paginate(things), with: Entities::Thing
      #   end
      class ListEndpointPagination < RuboCop::Cop::Base
        MSG = 'List routes must paginate. Use `:pagination` or a `per_page` param with a `values:` range, ' \
          'or disable with the bound, for example ' \
          '`-- capped at MAX_X (5)` or `-- fixed list from code`. ' \
          'https://docs.gitlab.com/development/api_styleguide/#paginating-list-endpoints'

        BUILTIN_PAGINATION_SETS = %i[pagination work_items_cursor_pagination_params].freeze
        SCOPE_METHODS = %i[params desc].to_set.freeze

        # @!method used_sets(node)
        def_node_search :used_sets, '(send nil? :use $...)'

        # @!method named_set_definitions(node)
        def_node_search :named_set_definitions, '(block (send nil? :params (sym $_)) _ $_)'

        # @!method declares_capped_per_page?(node)
        def_node_search :declares_capped_per_page?, <<~PATTERN
          (send nil? {:optional :requires} (sym :per_page) ...
            (hash <(pair (sym :values) {range (begin range)}) ...>))
        PATTERN

        # @!method declares_is_array?(node)
        def_node_search :declares_is_array?, <<~PATTERN
          {(send nil? :is_array true) (pair (sym :is_array) true)}
        PATTERN

        def on_new_investigation
          super
          @pagination_sets = nil
        end

        def on_block(node)
          return unless node.receiver.nil? && node.method?(:get)

          desc = preceding_blocks(node).find { |sibling| sibling.method?(:desc) }
          return unless desc && declares_is_array?(desc)
          return if paginated?(node)

          add_offense(node.send_node)
        end

        alias_method :on_numblock, :on_block
        alias_method :on_itblock, :on_block

        private

        def paginated?(route)
          [route, *route.each_ancestor(:block)].any? do |scope|
            preceding_blocks(scope).any? do |sibling|
              sibling.method?(:params) &&
                (uses_set?(sibling, pagination_sets) || declares_capped_per_page?(sibling))
            end
          end
        end

        def preceding_blocks(node)
          parent = node.parent
          return [] unless parent&.begin_type?

          parent.children[0...node.sibling_index].reverse.each_with_object([]) do |sibling, blocks|
            next unless sibling.type?(:block, :send)

            if SCOPE_METHODS.include?(sibling.method_name)
              blocks << sibling
            elsif sibling.block_type?
              break blocks
            end
          end
        end

        def pagination_sets
          @pagination_sets ||= begin
            sets = BUILTIN_PAGINATION_SETS + Array(cop_config['PaginationParams']).map(&:to_sym)
            definitions = named_set_definitions(processed_source.ast).to_a

            loop do
              added = definitions.filter_map do |name, body|
                next if sets.include?(name) || body.nil?

                name if uses_set?(body, sets) || declares_capped_per_page?(body)
              end
              break sets if added.empty?

              sets += added
            end
          end
        end

        def uses_set?(node, sets)
          used_sets(node).any? { |args| args.any? { |arg| arg.sym_type? && sets.include?(arg.value) } }
        end
      end
    end
  end
end
