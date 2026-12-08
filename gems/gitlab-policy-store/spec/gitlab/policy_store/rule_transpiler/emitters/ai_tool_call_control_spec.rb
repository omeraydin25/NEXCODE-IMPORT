# frozen_string_literal: true

require "spec_helper"
require "json"

RSpec.describe Gitlab::PolicyStore::RuleTranspiler::Emitters::AiToolCallControl do
  let(:fixtures_path) { File.expand_path("../../../../fixtures", __dir__) }
  let(:policy_8) { JSON.parse(File.read(File.join(fixtures_path, "ai_tool_call_control/policy_8_vectors.json"))) }

  def transpile(value)
    Gitlab::PolicyStore::RuleTranspiler.new({ "type" => "ai_tool_call_control", "value" => value }).transpile
  end

  def rule_fixture(name)
    File.read(File.join(fixtures_path, "rules/#{name}/rule.rego"))
  end

  describe "#ai_tool_call_control_statements" do
    context "with policy 8's command patterns" do
      it "regenerates ai_tool_call_control_command byte-for-byte" do
        rego = transpile("target" => "command", "blocked_patterns" => policy_8["blocked_patterns"])

        expect(rego).to eq(rule_fixture("ai_tool_call_control_command"))
      end
    end

    context "with a file target" do
      it "regenerates ai_tool_call_control_file byte-for-byte" do
        rego = transpile("target" => "file", "operations" => %w[read edit], "path_patterns" => ["(^|/)\\.env$"])

        expect(rego).to eq(rule_fixture("ai_tool_call_control_file"))
      end

      it "drops the operation condition when the operations include any" do
        rego = transpile("target" => "file", "operations" => %w[any read], "path_patterns" => ["(^|/)\\.env$"])

        expect(rego).not_to include("input.file.operation")
      end
    end

    context "with an mcp target" do
      it "regenerates ai_tool_call_control_mcp byte-for-byte" do
        rego = transpile(
          "target" => "mcp", "server_patterns" => ["postgres"], "input_patterns" => ["(?i)\\bdrop\\s+table\\b"]
        )

        expect(rego).to eq(rule_fixture("ai_tool_call_control_mcp"))
      end
    end

    context "with an unknown target" do
      it "refuses the rule" do
        expect { transpile("target" => "network", "blocked_patterns" => ["nc"]) }
          .to raise_error(Gitlab::PolicyStore::ValidationError,
            /target must be one of command, file, mcp, found "network"/)
      end
    end

    context "without a usable blocked pattern" do
      [nil, [], [" "], [42]].each do |blocked_patterns|
        it "refuses #{blocked_patterns.inspect}" do
          expect { transpile("target" => "command", "blocked_patterns" => blocked_patterns) }
            .to raise_error(Gitlab::PolicyStore::ValidationError, /requires at least one blocked pattern/)
        end
      end
    end

    context "with a pattern RE2 cannot compile" do
      {
        "command" => { "blocked_patterns" => ["npm\\s+publish", "(unclosed"] },
        "file" => { "operations" => %w[read], "path_patterns" => ["\\.env$", "(unclosed"] },
        "mcp" => { "server_patterns" => ["postgres"], "input_patterns" => ["(unclosed"] }
      }.each do |target, configuration|
        field = configuration.keys.last

        it "refuses the #{target} rule and names the field and the pattern" do
          expect { transpile(configuration.merge("target" => target)) }
            .to raise_error(Gitlab::PolicyStore::ValidationError,
              "rule 0: pattern in #{field} is not a valid RE2 regular expression: #{'(unclosed'.inspect}")
        end
      end
    end

    context "with a pattern RE2 compiles but the policy engine cannot run" do
      ["\\Q.env\\E", "\\C"].each do |pattern|
        {
          "command" => { "blocked_patterns" => ["npm\\s+publish", pattern] },
          "file" => { "operations" => %w[read], "path_patterns" => ["\\.env$", pattern] },
          "mcp" => { "server_patterns" => ["postgres"], "tool_patterns" => [pattern] }
        }.each do |target, configuration|
          field = configuration.keys.last

          it "refuses #{pattern} in the #{target} rule and names the field and the pattern" do
            expect { transpile(configuration.merge("target" => target)) }
              .to raise_error(Gitlab::PolicyStore::ValidationError,
                "rule 0: pattern in #{field} is not supported by the policy engine: #{pattern.inspect}")
          end
        end
      end

      it "refuses \\C for Go even when GLAZ would compile it" do
        allow(Gitlab::PolicyStore::RegoValidator).to receive(:unsupported_regexes).and_return({})

        expect { transpile("target" => "command", "blocked_patterns" => ["a\\Cb"]) }
          .to raise_error(Gitlab::PolicyStore::ValidationError,
            'rule 0: pattern in blocked_patterns is not supported by the policy engine: "a\\\\Cb"')
      end

      it "accepts an escaped backslash followed by C" do
        expect(transpile("target" => "command", "blocked_patterns" => ["\\\\C"])).to include('"\\\\\\\\C"')
      end
    end

    context "with a pattern whose compiled form is over the policy engine's size limit" do
      {
        "\\w{5}" => { "target" => "command", "blocked_patterns" => ["npm\\s+publish", "\\w{5}"] },
        "\\pL{20}" => { "target" => "file", "operations" => %w[read], "path_patterns" => ["\\pL{20}"] },
        "\\w+@\\w+\\.\\w+" => {
          "target" => "mcp", "server_patterns" => ["postgres"], "input_patterns" => ["\\w+@\\w+\\.\\w+"]
        }
      }.each do |pattern, configuration|
        field = configuration.keys.last

        it "refuses #{pattern} in the #{configuration['target']} rule and names the field and the pattern" do
          expect { transpile(configuration) }
            .to raise_error(Gitlab::PolicyStore::ValidationError,
              "rule 0: pattern in #{field} is over the policy engine's compiled regex size limit: #{pattern.inspect}")
        end
      end

      it "accepts the same count on an explicit ASCII class" do
        expect(transpile("target" => "command", "blocked_patterns" => ["[A-Za-z0-9_]{5}"]))
          .to include("[A-Za-z0-9_]{5}")
      end
    end

    context "with a file target missing its operations or paths" do
      {
        { "path_patterns" => ["\\.env$"] } => /requires at least one file operation/,
        { "operations" => [], "path_patterns" => ["\\.env$"] } => /requires at least one file operation/,
        { "operations" => %w[read rename], "path_patterns" => ["\\.env$"] } =>
          /file operations must be among any, read, write, edit, delete, found "rename"/,
        { "operations" => %w[read] } => /requires at least one path pattern/
      }.each do |configuration, refusal|
        it "refuses #{configuration.inspect}" do
          expect { transpile(configuration.merge("target" => "file")) }
            .to raise_error(Gitlab::PolicyStore::ValidationError, refusal)
        end
      end
    end

    context "with an mcp target without patterns" do
      it "refuses the rule" do
        expect { transpile("target" => "mcp", "server_patterns" => [], "tool_patterns" => [" "]) }
          .to raise_error(Gitlab::PolicyStore::ValidationError,
            /requires at least one of server, tool or input patterns/)
      end
    end
  end

  describe "shared test vectors" do
    vector_fixture_paths = Dir[File.expand_path("../../../../fixtures/ai_tool_call_control/*_vectors.json", __dir__)]

    def rule_from(fixture)
      { "target" => "command" }.merge(fixture.except("vectors"))
    end

    def context_for(target, vector)
      facet_object = target == "command" ? { "raw" => vector["command"] } : vector.except("matches")

      { "tool" => { "facet" => target }, target => facet_object }
    end

    def matched_in_re2?(rule, vector)
      case rule["target"]
      when "command" then any_partial_match?(rule["blocked_patterns"], vector["command"])
      when "file"
        operation_covered = rule["operations"].include?("any") || rule["operations"].include?(vector["operation"])
        operation_covered && any_partial_match?(rule["path_patterns"], vector["path"])
      when "mcp"
        { "server_patterns" => "server", "tool_patterns" => "tool", "input_patterns" => "input" }
          .all? { |field, key| rule[field].nil? || any_partial_match?(rule[field], vector[key]) }
      end
    end

    def any_partial_match?(patterns, text)
      patterns.any? { |pattern| RE2::Regexp.new(pattern).partial_match?(text) }
    end

    it "finds the vector fixtures" do
      expect(vector_fixture_paths).not_to be_empty
    end

    vector_fixture_paths.each do |path|
      context "with #{File.basename(path)}" do
        let(:rule) { rule_from(JSON.parse(File.read(path))) }
        let(:vectors) { JSON.parse(File.read(path))["vectors"] }

        it "match in GLAZ exactly as listed", :aggregate_failures do
          rego = transpile(rule)
          engine = Gitlab::Glaz::GovernPolicyEngine.new

          vectors.each do |vector|
            context = context_for(rule["target"], vector)
            result = engine.debug_evaluate(policy_rego: rego, context: context, query: "data.governance.violation")

            expect(result[:error]).to be_nil
            expect(result[:result].any?).to eq(vector["matches"]),
              "expected #{vector.except('matches').inspect} to match: #{vector['matches']}"
          end
        end

        it "match in RE2 exactly as listed", :aggregate_failures do
          vectors.each do |vector|
            expect(matched_in_re2?(rule, vector)).to eq(vector["matches"]),
              "expected #{vector.except('matches').inspect} to match: #{vector['matches']}"
          end
        end
      end
    end

    # GLAZ reads \s, \w, \d and \b as Unicode, where RE2 and Go read them as ASCII only.
    context "with non-ASCII input" do
      [
        [{ "target" => "command", "blocked_patterns" => ['npm\spublish'] },
          { "command" => "npm\u00A0publish" }, true, false],
        [{ "target" => "command", "blocked_patterns" => ['npm\spublish'] },
          { "command" => "npm\vpublish" }, true, false],
        [{ "target" => "command", "blocked_patterns" => ['npm[ \t]publish'] },
          { "command" => "npm\u00A0publish" }, false, false],
        [{ "target" => "file", "operations" => ["any"], "path_patterns" => ['^secret_\w+\.txt$'] },
          { "operation" => "read", "path" => "secret_\u00E9.txt" }, true, false],
        [{ "target" => "file", "operations" => ["any"], "path_patterns" => ['^backup_\d+$'] },
          { "operation" => "read", "path" => "backup_\u0663" }, true, false],
        [{ "target" => "command", "blocked_patterns" => ['\bdrop\b'] },
          { "command" => "\u00E9drop" }, false, true]
      ].each do |rule, vector, matches_in_glaz, matches_in_re2|
        it "matches #{vector.values.last.inspect} against #{rule.values.last.first} " \
          "in GLAZ: #{matches_in_glaz}, in RE2: #{matches_in_re2}", :aggregate_failures do
          result = Gitlab::Glaz::GovernPolicyEngine.new.debug_evaluate(
            policy_rego: transpile(rule), context: context_for(rule["target"], vector),
            query: "data.governance.violation"
          )

          expect(result[:error]).to be_nil
          expect(result[:result].any?).to eq(matches_in_glaz)
          expect(matched_in_re2?(rule, vector)).to eq(matches_in_re2)
        end
      end
    end
  end
end
