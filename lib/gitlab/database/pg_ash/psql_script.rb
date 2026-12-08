# frozen_string_literal: true

module Gitlab
  module Database
    module PgAsh
      # Turns the vendored pg_ash script, written for psql, into SQL that PostgreSQL runs as one statement.
      #
      # psql runs the lines that start with a backslash itself. Only the lines and blocks below are accepted,
      # exactly as upstream writes them, and any other line that starts with a backslash raises. Plain Ruby, because
      # tooling/lib/tooling/pg_ash_vendor.rb runs it outside Rails to check a release before vendoring it.
      module PsqlScript
        UnsupportedCommandError = Class.new(StandardError)

        DROPPED_LINES = [
          '\set ON_ERROR_ROLLBACK off',
          '\set ON_ERROR_STOP on',
          '\unset pg_ash_install_in_migration_transaction'
        ].freeze

        # Upstream's migration scripts run the installer inside their own transaction ("include mode"). GitLab runs
        # it on its own, so \gset ends the query that decides the mode and only the \else branches apply.
        INCLUDE_MODE_BLOCKS = {
          "\\gset\n\\if :pg_ash_install_in_migration_transaction\n\\else\nbegin;\n\\endif\n" => ";\nbegin;\n",
          "\\if :pg_ash_install_in_migration_transaction\n\\else\ncommit;\n\\endif\n" => "commit;\n"
        }.freeze

        # Each of these wraps the installer once, so a second copy, inside a function body say, is never dropped.
        ACCEPTED_ONCE = (DROPPED_LINES.map { |line| "#{line}\n" } + INCLUDE_MODE_BLOCKS.keys).freeze

        PSQL_COMMAND = /^[ \t]*\\.*$/

        # @param script [String] the vendored psql script
        # @return [String] the script as plain SQL
        # @raise [UnsupportedCommandError] when a psql command is not accepted, or an accepted one repeats
        def self.to_sql(script)
          repeated = ACCEPTED_ONCE.find { |accepted| script.scan(accepted).size > 1 }
          if repeated
            raise UnsupportedCommandError,
              "The pg_ash script repeats a psql command GitLab accepts once: #{repeated.lines.first.strip}"
          end

          sql = INCLUDE_MODE_BLOCKS.reduce(script) { |text, (block, replacement)| text.gsub(block, replacement) }
          sql = sql.each_line.reject { |line| DROPPED_LINES.include?(line.chomp) }.join

          command = sql[PSQL_COMMAND]
          return sql unless command

          raise UnsupportedCommandError, "The pg_ash script has a psql command GitLab cannot run: #{command.strip}"
        end
      end
    end
  end
end
