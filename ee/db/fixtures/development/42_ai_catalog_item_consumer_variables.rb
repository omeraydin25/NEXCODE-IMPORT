# frozen_string_literal: true

# Seeds ai_catalog_item_consumer_variables so migrations touching the table are exercised by
# db:migrate:multi-version-upgrade.
class Gitlab::Seeder::AiCatalogItemConsumerVariables # rubocop:disable Style/ClassAndModuleChildren -- seeder convention
  TABLE = 'ai_catalog_item_consumer_variables'
  Variable = ::Ai::Catalog::ItemConsumerVariable

  def seed!
    if Variable.exists?
      print '.'
      return
    end

    project = Project.not_mass_generated.first
    return warn "\nSkipping #{TABLE} seeds: no project available" unless project

    item_consumer = FactoryBot.create(
      :ai_catalog_item_consumer,
      project: project,
      item: FactoryBot.create(:ai_catalog_flow, organization: project.organization)
    )

    [['SEEDED_FLOW_TOKEN', 'seeded-secret-1', true], ['SEEDED_FLOW_URL', 'https://example.com', false]]
      .each do |key, value, masked|
        Variable.create!(
          ai_catalog_item_consumer_id: item_consumer.id, project_id: item_consumer.project_id,
          key: key, value: value, masked: masked
        )
      end

    print '.'
  end
end

Gitlab::Seeder.quiet do
  puts "\nGenerating ai_catalog_item_consumer_variables"

  Gitlab::Seeder::AiCatalogItemConsumerVariables.new.seed!
rescue StandardError => e
  warn "\nError seeding ai_catalog_item_consumer_variables: #{e}"
end
