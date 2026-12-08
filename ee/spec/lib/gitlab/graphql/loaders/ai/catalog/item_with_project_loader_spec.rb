# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Graphql::Loaders::Ai::Catalog::ItemWithProjectLoader, feature_category: :ai_catalog_curation do
  let_it_be(:user) { create(:user) }
  let_it_be(:group) { create(:group) }
  let_it_be(:projects) { create_list(:project, 3, group: group) }
  let_it_be(:items) { projects.map { |project| create(:ai_catalog_item, project: project) } }
  let_it_be(:item_without_project) { create(:ai_catalog_item, project: nil) }

  def load(records)
    records.map { |item| described_class.new(item, user).find }.map(&:sync)
  end

  # Factory-created items already have `project` loaded, which the loader skips.
  def fresh(records)
    Ai::Catalog::Item.id_in(records).order(:id).to_a
  end

  it 'returns the items themselves' do
    expect(load(fresh(items))).to eq(items)
  end

  it 'returns an item that has no project' do
    expect(load(fresh([item_without_project]))).to eq([item_without_project])
  end

  it 'loads the project, its organization, route and setting for every item in one batch', :aggregate_failures do
    loaded = load(fresh(items))

    expect(loaded.map(&:project)).to eq(projects)
    expect(loaded).to all(satisfy { |item| item.association(:project).loaded? })
    expect(loaded).to all(satisfy { |item| item.association(:organization).loaded? })
    expect(loaded.map(&:project)).to all(satisfy { |project| project.association(:route).loaded? })
    expect(loaded.map(&:project)).to all(satisfy { |project| project.association(:project_setting).loaded? })
    expect(loaded.map(&:project)).to all(satisfy { |project| project.namespace.association(:route).loaded? })
  end

  it 'does not run more queries for more items' do
    two_items = fresh(items.first(2))
    all_items = fresh(items)

    control = ActiveRecord::QueryRecorder.new(skip_cached: false) { load(two_items) }
    BatchLoader::Executor.clear_current

    expect { load(all_items) }.not_to exceed_all_query_limit(control)
  end

  it 'does not preload a single item', :aggregate_failures do
    one_item = fresh(items.first(1))

    expect { load(one_item) }.not_to exceed_query_limit(0)
    expect(one_item.first.association(:project)).not_to be_loaded
  end

  it 'does not preload items that ItemPolicyPreloader already preloaded' do
    records = fresh(items + [item_without_project])
    Ai::Catalog::Preloaders::ItemPolicyPreloader.new(records, user).execute

    expect { load(records) }.not_to exceed_query_limit(0)
  end

  it 'preloads items whose project was loaded without its policy data' do
    records = fresh(items)
    records.each(&:project)

    expect(load(records).map(&:project)).to all(satisfy { |project| project.association(:route).loaded? })
  end
end
