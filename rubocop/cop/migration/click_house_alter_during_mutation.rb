# frozen_string_literal: true

require_relative '../../migration_helpers'

module RuboCop
  module Cop
    module Migration
      # ClickHouse Cloud rejects an `ALTER` on a table with `CANNOT_ASSIGN_ALTER` while an
      # earlier mutation on that table is still running. CI/CD runs a single ClickHouse server,
      # which does not reliably reject it, so the migration passes there and fails on GitLab.com.
      #
      # When a statement that starts a mutation is not the last statement in `up` or `down`,
      # every `ALTER` in the method must use `execute_when_idle`. A later statement can fail, and
      # the retry reruns the method from the top while the mutation may still be running.
      # The cop does not track table names, so it also flags `ALTER`s on other tables.
      # `execute_when_idle` on an idle table runs the statement once.
      #
      # Statements in helper methods are checked where they are called. Bodies of iterator
      # blocks such as `each`, and of `for` and `while` loops, are read twice, because a later
      # pass runs after an earlier pass's mutation.
      #
      # The autocorrect is unsafe. When the mutation runs longer than `execute_when_idle` waits,
      # the fix is to make the mutation the last statement in the method instead.
      #
      # @example
      #   # bad
      #   execute 'ALTER TABLE t DROP PROJECTION IF EXISTS p SETTINGS mutations_sync = 0'
      #   execute 'ALTER TABLE t ADD COLUMN IF NOT EXISTS c UInt8'
      #
      #   # good
      #   execute_when_idle 'ALTER TABLE t DROP PROJECTION IF EXISTS p SETTINGS mutations_sync = 0'
      #   execute_when_idle 'ALTER TABLE t ADD COLUMN IF NOT EXISTS c UInt8'
      #
      #   # good: the mutation is the last statement
      #   execute 'ALTER TABLE t ADD PROJECTION IF NOT EXISTS p (SELECT * ORDER BY id)'
      #   execute 'ALTER TABLE t MATERIALIZE PROJECTION p'
      class ClickHouseAlterDuringMutation < RuboCop::Cop::Base
        extend AutoCorrector
        include MigrationHelpers

        MSG = 'This `ALTER` can run while the background mutation started on line %{line} is unfinished. ' \
          'Make the mutation the last statement in the method, or use `execute_when_idle` for every `ALTER` ' \
          'in the method. See https://docs.gitlab.com/development/database/clickhouse/clickhouse_within_gitlab/' \
          '#order-alter-statements-around-background-mutations'

        ENTRY_POINTS = %i[up down].freeze
        MAX_HELPER_DEPTH = 5
        ITERATOR = /
          \A(?:each\w*|reverse_each|with_index|with_object|find_each|map|collect|flat_map|filter_map
          |select|filter|reject|times|upto|downto|step|loop|cycle)\z
        /x
        LOOPS = %i[for while until while_post until_post].freeze

        ALTER_TABLE = /\bALTER\s+TABLE\s+[`"\w.]*(?:\#\{[^}]+\}[`"\w.]*)*(?:\s+ON\s+CLUSTER\s+\S+)?/i
        SQL_COMMENT = %r{--[^\n]*|/\*.*?\*/}m
        SQL_STRING = /'(?:[^'\\]|\\.)*'/

        # See https://clickhouse.com/docs/sql-reference/statements/alter#mutations
        MUTATION = /
          \bMATERIALIZE\s+(?:INDEX|PROJECTION|COLUMN|TTL|STATISTICS?)\b
          | \b(?:DROP|CLEAR)\s+PROJECTION\b
          | \bDROP\s+(?:INDEX|STATISTICS?)\b
          | \bCLEAR\s+(?:COLUMN|INDEX|STATISTICS?)\b
          | \bRENAME\s+COLUMN\b
          | \bAPPLY\s+(?:DELETED\s+MASK|PATCHES)\b
          | (?:\A|,)\s*(?:DELETE\b|UPDATE\b)
        /xi
        TTL_CHANGE = /\bMODIFY\s+(?:TTL\b|COLUMN\b[^,]*\bTTL\b)/i
        NO_TTL_MATERIALIZE = /\bmaterialize_ttl_after_modify\s*=\s*0\b/i

        Statement = Struct.new(:node, :alter, :mutation, keyword_init: true)

        # @!method execute_call(node)
        def_node_matcher :execute_call, <<~PATTERN
          (send nil? {:execute :execute_when_idle} $_ ...)
        PATTERN

        # @!method sql_literal(node)
        def_node_matcher :sql_literal, <<~PATTERN
          {${str dstr} (send ${str dstr} {:squish :strip})}
        PATTERN

        def on_class(node)
          return unless in_click_house_migration?(node)
          return unless time_enforced?(node)

          # An instance method wins over a class method with the same name.
          @defs = own_descendants(node, :defs, :def).sort_by { |d| d.def_type? ? 1 : 0 }
            .to_h { |def_node| [def_node.method_name, def_node] }

          ENTRY_POINTS.each do |name|
            check(statements(@defs[name].body, 0)) if @defs[name]
          end
        end

        private

        def own_descendants(class_node, *types)
          class_node.each_descendant(*types).select { |desc| desc.each_ancestor(:class).first.equal?(class_node) }
        end

        # @return [Array<Statement>] the `execute` calls in the order they would run
        def statements(node, depth)
          return [] unless node.is_a?(::RuboCop::AST::Node)

          if node.send_type?
            return [statement_for(node)] if execute_call(node)
            return helper_statements(node, depth) if helper_call?(node)
          end

          return block_statements(node, depth) if node.any_block_type?
          return loop_statements(node, depth) if LOOPS.include?(node.type)

          node.children.flat_map { |child| statements(child, depth) }
        end

        def helper_call?(node)
          node.receiver.nil? && @defs.key?(node.method_name) && !ENTRY_POINTS.include?(node.method_name)
        end

        def helper_statements(node, depth)
          return [] if depth >= MAX_HELPER_DEPTH

          node.arguments.flat_map { |arg| statements(arg, depth) } +
            statements(@defs[node.method_name].body, depth + 1)
        end

        def block_statements(node, depth)
          body = statements(node.body, depth)

          statements(node.send_node, depth) + body + (node.method_name.to_s.match?(ITERATOR) ? body : [])
        end

        def loop_statements(node, depth)
          head = node.for_type? ? node.collection : node.condition
          body = statements(node.body, depth)

          statements(head, depth) + body + body
        end

        def statement_for(node)
          sql_node = sql_literal(execute_call(node))
          sql = sql_node && sql_text(sql_node).gsub(SQL_COMMENT, '')
          match = sql && ALTER_TABLE.match(sql)

          Statement.new(node: node, alter: !match.nil?, mutation: !match.nil? && mutation?(match.post_match))
        end

        def sql_text(sql_node)
          sql_node.heredoc? ? sql_node.loc.heredoc_body.source : sql_node.source
        end

        # @note A mutation sent with `mutations_sync` still counts: when the HTTP read timeout fails
        #   the statement, the mutation keeps running and the retry races it.
        def mutation?(commands)
          commands = commands.gsub(SQL_STRING, "''")

          MUTATION.match?(commands) || (TTL_CHANGE.match?(commands) && !NO_TTL_MATERIALIZE.match?(commands))
        end

        # @note Anything after a mutation can fail and rerun the method while the mutation still runs.
        def check(statements)
          mutation = statements[0...-1].find(&:mutation)
          return unless mutation

          message = format(MSG, line: mutation.node.first_line)

          statements.each do |statement|
            next unless statement.alter && statement.node.method?(:execute)

            add_offense(statement.node.loc.selector, message: message) do |corrector|
              corrector.replace(statement.node.loc.selector, 'execute_when_idle')
            end
          end
        end
      end
    end
  end
end
