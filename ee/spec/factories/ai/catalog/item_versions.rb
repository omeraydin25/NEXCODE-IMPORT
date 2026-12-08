# frozen_string_literal: true

FactoryBot.define do
  factory :ai_catalog_item_version, class: 'Ai::Catalog::ItemVersion' do
    sequence(:version) { |n| "#{n}.0.99" }
    schema_version { 1 }
    for_agent
    release_date { nil }

    factory :ai_catalog_agent_version, traits: [:for_agent]
    factory :ai_catalog_flow_version, traits: [:for_flow]
    factory :ai_catalog_agent_referenced_flow_version, traits: [:for_agent_referenced_flow]
    factory :ai_catalog_third_party_flow_version, traits: [:for_third_party_flow]
    factory :ai_catalog_skill_version, traits: [:for_skill]
    factory :ai_catalog_software_factory_version, traits: [:for_software_factory]

    trait :released do
      release_date { Time.current }
    end

    trait :draft do
      release_date { nil }
    end

    trait :deprecated do
      deprecated { true }
    end

    trait :for_agent do
      item { association :ai_catalog_agent }
      dws_flow_config_validated { true }
      definition do
        {
          'system_prompt' => 'Talk like a pirate!',
          'tools' => [1],
          'user_prompt' => ''
        }
      end
    end

    trait :for_agent_referenced_flow do
      schema_version { ::Ai::Catalog::ItemVersion::AGENT_REFERENCED_FLOW_SCHEMA_VERSION }
      item { association :ai_catalog_flow }
      dws_flow_config_validated { true }
      definition do
        {
          'triggers' => [],
          'steps' => []
        }
      end
    end

    trait :for_flow do
      schema_version { ::Ai::Catalog::ItemVersion::FLOW_SCHEMA_VERSION }
      item { association :ai_catalog_flow }
      dws_flow_config_validated { true }
      definition do
        {
          'version' => 'v1',
          'environment' => 'ambient',
          'components' => [
            {
              'name' => 'main_agent',
              'type' => 'AgentComponent',
              'prompt_id' => 'test_prompt'
            }
          ],
          'routers' => [],
          'flow' => {
            'entry_point' => 'main_agent'
          },
          'yaml_definition' => <<~YAML
            version: v1
            environment: ambient
            components:
              - name: main_agent
                type: AgentComponent
                prompt_id: test_prompt
            routers: []
            flow:
              entry_point: main_agent
          YAML
        }
      end
    end

    trait :for_third_party_flow do
      item { association :ai_catalog_third_party_flow }
      definition do
        {
          'injectGatewayToken' => true,
          'image' => 'node:22-slim',
          'commands' => ['/bin/bash'],
          'variables' => %w[VAL1 VAL2],
          'yaml_definition' => <<~YAML
            injectGatewayToken: true
            image: node:22-slim
            commands:
              - /bin/bash
            variables:
              - VAL1
              - VAL2
          YAML
        }
      end
    end

    trait :for_skill do
      transient do
        # Item#name must match the skill directory, so default to the item's name.
        directory { item&.name }
      end

      schema_version { ::Ai::Catalog::ItemVersion::SKILL_SCHEMA_VERSION }
      item { association :ai_catalog_skill }
      sequence(:definition) do |n|
        {
          'path' => "skills/#{directory || "skill-#{n}"}/SKILL.md",
          'git_ref' => 'main',
          'blob_sha' => format('%040x', n)
        }
      end
    end

    trait :for_software_factory do
      item { association :ai_catalog_software_factory }
      definition do
        { 'schema' => 2, 'name' => 'My factory', 'stages' => {}, 'system' => { 'definition_version' => 1 },
          'yaml_definition' => "schema: 2\nname: My factory\n" }
      end
    end

    after(:create) do |version, _|
      item = version.item
      item.latest_version = version
      item.latest_released_version = version if version.released?
      item.save!
    end
  end
end
