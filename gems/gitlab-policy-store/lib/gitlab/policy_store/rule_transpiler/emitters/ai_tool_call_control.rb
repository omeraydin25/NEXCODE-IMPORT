# frozen_string_literal: true

require "re2"

module Gitlab
  module PolicyStore
    class RuleTranspiler
      module Emitters
        # Patterns are RE2 because glab matches the same patterns with Go's regexp, and
        # GLAZ with Rust's regex crate: RE2 syntax is what all three read the same way.
        class AiToolCallControl < Base
          TARGETS = %w[command file mcp].freeze
          FILE_OPERATIONS = %w[any read write edit delete].freeze
          MCP_PATTERN_FIELDS = { "server" => "server_patterns", "tool" => "tool_patterns",
                                 "input" => "input_patterns" }.freeze

          # RE2 reads `\C` as any byte, but Go's regexp refuses it, so glab could not run the rule.
          GO_UNSUPPORTED_ESCAPE = /(?<!\\)(?:\\\\)*\\C/

          def ai_tool_call_control_statements
            case configuration["target"]
            when "command" then [command_rule]
            when "file" then [file_rule]
            when "mcp" then [mcp_rule]
            else
              invalid!("ai_tool_call_control rule target must be one of #{TARGETS.join(', ')}, " \
                "found #{reported_value(configuration['target'])}")
            end
          end

          private

          def command_rule
            invalid!("ai_tool_call_control rule requires at least one blocked pattern") if blocked_patterns.empty?

            validate_patterns("blocked_patterns", blocked_patterns)

            violation_rule(details: pattern_details(%w[pattern]), conditions: command_conditions)
          end

          def file_rule
            invalid!("ai_tool_call_control file target requires at least one file operation") if file_operations.empty?

            unknown_operations = file_operations - FILE_OPERATIONS
            if unknown_operations.any?
              invalid!("ai_tool_call_control file operations must be among #{FILE_OPERATIONS.join(', ')}, " \
                "found #{reported_value(unknown_operations.first)}")
            end

            invalid!("ai_tool_call_control file target requires at least one path pattern") if path_patterns.empty?

            validate_patterns("path_patterns", path_patterns)

            violation_rule(details: pattern_details(%w[pattern]), conditions: file_conditions)
          end

          def mcp_rule
            if populated_mcp_patterns.empty?
              invalid!("ai_tool_call_control mcp target requires at least one of server, tool or input patterns")
            end

            populated_mcp_patterns.each { |field, patterns| validate_patterns(MCP_PATTERN_FIELDS[field], patterns) }

            violation_rule(details: pattern_details(mcp_pattern_variables), conditions: mcp_conditions)
          end

          # One unsupported pattern makes GLAZ fail the whole policy at evaluation, so each
          # is also checked against GLAZ's regex engine and Go's.
          def validate_patterns(field, patterns)
            patterns.each do |pattern|
              next if RE2::Regexp.new(pattern, log_errors: false).ok?

              invalid!("pattern in #{field} is not a valid RE2 regular expression: #{reported_value(pattern)}")
            end

            go_unsupported = patterns.find { |pattern| GO_UNSUPPORTED_ESCAPE.match?(pattern) }
            refuse_pattern(field, go_unsupported, :unsupported) if go_unsupported

            pattern, refusal = RegoValidator.unsupported_regexes(patterns).first
            refuse_pattern(field, pattern, refusal) if pattern
          end

          def refuse_pattern(field, pattern, refusal)
            problem = if refusal == :too_large
                        "is over the policy engine's compiled regex size limit"
                      else
                        "is not supported by the policy engine"
                      end

            invalid!("pattern in #{field} #{problem}: #{reported_value(pattern)}")
          end

          def pattern_details(variables)
            fields = [%("rule_index": #{rule_index})] + variables.map { |variable| %("#{variable}": #{variable}) }

            "{#{fields.join(', ')}}"
          end

          # A `:=` binding, not `some pattern in`, because Regorus rejects `some X in`
          # when another rule in the merged program declares X.
          def command_conditions
            [
              'input.tool.facet == "command"',
              "pattern := #{rego_set(blocked_patterns)}[_]",
              "regex.match(pattern, input.command.raw)",
              'msg := "the command matches a blocked pattern"'
            ]
          end

          def file_conditions
            [
              'input.tool.facet == "file"',
              *file_operation_conditions,
              "pattern := #{rego_set(path_patterns)}[_]",
              "regex.match(pattern, input.file.path)",
              'msg := "the file operation matches a blocked path"'
            ]
          end

          def file_operation_conditions
            return [] if file_operations.include?("any")

            ["input.file.operation in #{rego_set(file_operations)}"]
          end

          def mcp_conditions
            pattern_conditions = populated_mcp_patterns.flat_map do |field, patterns|
              [
                "#{field}_pattern := #{rego_set(patterns)}[_]",
                "regex.match(#{field}_pattern, input.mcp.#{field})"
              ]
            end

            ['input.tool.facet == "mcp"', *pattern_conditions, 'msg := "the MCP tool call matches a blocked pattern"']
          end

          def mcp_pattern_variables
            populated_mcp_patterns.keys.map { |field| "#{field}_pattern" }
          end

          def blocked_patterns
            @blocked_patterns ||= sorted_unique_strings_from(configuration["blocked_patterns"])
          end

          def file_operations
            @file_operations ||= sorted_unique_strings_from(configuration["operations"])
          end

          def path_patterns
            @path_patterns ||= sorted_unique_strings_from(configuration["path_patterns"])
          end

          def populated_mcp_patterns
            @populated_mcp_patterns ||= MCP_PATTERN_FIELDS
              .transform_values { |key| sorted_unique_strings_from(configuration[key]) }
              .reject { |_field, patterns| patterns.empty? }
          end
        end
      end
    end
  end
end
