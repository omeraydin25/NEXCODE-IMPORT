# frozen_string_literal: true

require "spec_helper"
require "json"
require "tmpdir"

RSpec.describe Gitlab::PolicyStore::ToolCallCatalog do
  around do |example|
    described_class.instance_variable_set(:@all, nil)
    example.run
  ensure
    described_class.instance_variable_set(:@all, nil)
  end

  describe ".all" do
    it "pins the preset ids, which rules created from an entry keep" do
      expect(described_class.all.map { |entry| entry[:id] }).to eq(%w[
        command_publish_artifacts
        file_agent_configuration
        file_change_ci_definitions
        file_cloud_provider_credentials
        file_container_and_cluster_credentials
        file_cryptocurrency_wallets
        file_database_credentials
        file_delete_ci_definitions
        file_deployment_and_platform_tokens
        file_environment_and_secret_files
        file_git_configuration_and_credentials
        file_package_registry_tokens
        file_private_keys_and_certificates
        file_secret_manager_tokens
        file_shell_history
        file_shell_startup_files
        file_signing_keys_and_keychains
        file_ssh_keys_and_configuration
        file_terraform_credentials
        mcp_known_malicious_servers
        mcp_risky_database_calls
      ])
    end

    it "gives every entry a name, description and developer message", :aggregate_failures do
      entries = described_class.all

      entries.each do |entry|
        expect(entry.values_at(:name, :description, :message)).to all(be_a(String).and(match(/\S/)))
      end
    end

    it "is frozen down to each entry's patterns" do
      expect(described_class.all).to be_frozen
      expect(described_class.all.first[:value].values.flatten).to all(be_frozen)
    end

    context "with a malformed entry" do
      def with_catalog_entry(entry, file_id: entry["id"])
        Dir.mktmpdir do |directory|
          File.write(File.join(directory, "#{file_id}.json"), JSON.generate(entry))
          stub_const("#{described_class}::DIRECTORY", directory)

          yield
        end
      end

      let(:valid_entry) do
        {
          "id" => "command_example", "name" => "Example", "description" => "An example.",
          "value" => { "target" => "command", "blocked_patterns" => ["npm\\s+publish"] },
          "action" => "block", "message" => "Blocked.", "enabled" => true, "vectors" => []
        }
      end

      {
        "a missing key" => [->(entry) { entry.except("message") }, /is missing message/],
        "an unknown key" => [->(entry) { entry.merge("mode" => "enforce") }, /has unknown keys mode/],
        "an unsupported action" => [->(entry) { entry.merge("action" => "require_approval") },
          /action must be one of block, ask_user/],
        "a non-boolean enabled" => [->(entry) { entry.merge("enabled" => "yes") }, /enabled must be true or false/],
        "an invalid rule value" => [->(entry) { entry.merge("value" => { "target" => "network" }) },
          /target must be one of command, file, mcp/]
      }.each do |label, (change, refusal)|
        it "refuses #{label}" do
          with_catalog_entry(change.call(valid_entry), file_id: "command_example") do
            expect { described_class.all }.to raise_error(Gitlab::PolicyStore::ValidationError, refusal)
          end
        end
      end

      it "names the entry when the emitter rejects its value" do
        entry = valid_entry.merge("value" => { "target" => "command", "blocked_patterns" => ["npm("] })

        with_catalog_entry(entry) do
          expect { described_class.all }.to raise_error(
            Gitlab::PolicyStore::ValidationError,
            /tool call catalog entry command_example has an invalid value: .*not a valid RE2 regular expression/
          )
        end
      end

      it "refuses an entry stored under another file name" do
        with_catalog_entry(valid_entry, file_id: "command_renamed") do
          expect { described_class.all }
            .to raise_error(Gitlab::PolicyStore::ValidationError, /must be stored in a file named after its id/)
        end
      end
    end
  end

  describe ".find" do
    it "returns the entry with the id" do
      expect(described_class.find("mcp_known_malicious_servers")).to include(action: "block")
    end

    it "returns nil for an unknown id" do
      expect(described_class.find("unknown")).to be_nil
    end
  end

  describe "entry vectors" do
    def context_for(target, vector)
      facet_object = target == "command" ? { "raw" => vector["command"] } : vector.except("matches", "raw_matches")

      { "tool" => { "facet" => target }, target => facet_object }
    end

    catalog_entries = described_class.all

    catalog_entries.each do |entry|
      it "match #{entry[:id]} in GLAZ exactly as listed", :aggregate_failures do
        rego = Gitlab::PolicyStore::RuleTranspiler
          .new({ "type" => "ai_tool_call_control", "value" => entry[:value] }).transpile
        engine = Gitlab::Glaz::GovernPolicyEngine.new

        expect(entry[:vectors]).not_to be_empty

        entry[:vectors].each do |vector|
          result = engine.debug_evaluate(
            policy_rego: rego, context: context_for(entry[:value]["target"], vector), query: "data.governance.violation"
          )

          # `matches` is what glab enforces after normalising the input; `raw_matches`
          # overrides it when GLAZ gives a different result for the raw input.
          expected = vector.fetch("raw_matches", vector["matches"])
          outcome = "match: #{expected}"
          outcome += " (glab outcome: #{vector['matches']})" unless expected == vector["matches"]

          expect(result[:error]).to be_nil
          expect(result[:result].any?).to eq(expected),
            "expected #{vector.except('matches', 'raw_matches').inspect} to #{outcome}"
        end
      end
    end
  end
end
