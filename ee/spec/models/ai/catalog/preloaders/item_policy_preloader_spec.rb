# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::Catalog::Preloaders::ItemPolicyPreloader, feature_category: :ai_catalog_curation do
  let_it_be(:user) { create(:user) }
  let_it_be(:group) { create(:group) }
  let_it_be(:projects) { create_list(:project, 2, group: group) }
  let_it_be(:items) { projects.map { |project| create(:ai_catalog_item, project: project) } }
  let_it_be(:item_without_project) { create(:ai_catalog_item, project: nil) }

  def reload(records)
    Ai::Catalog::Item.id_in(records).order(:id).to_a
  end

  describe '#execute' do
    it 'preloads the organization and project of each item', :aggregate_failures do
      loaded = reload(items)

      described_class.new(loaded, user).execute

      expect(loaded.map(&:project)).to match_array(projects)
      expect(loaded).to all(satisfy { |item| item.association(:organization).loaded? })
      expect(loaded).to all(satisfy { |item| item.association(:project).loaded? })
      expect(loaded.map(&:project)).to all(satisfy { |project| project.association(:project_setting).loaded? })
      expect(loaded.map(&:project)).to all(satisfy { |project| project.association(:route).loaded? })
    end

    it 'shares one preloaded root ancestor across projects in the same top-level group', :aggregate_failures do
      loaded = reload(items)

      described_class.new(loaded, user).execute

      root_ancestors = loaded.map { |item| item.project.root_ancestor }
      expect(root_ancestors.first).to eq(group)
      expect(root_ancestors.first).to be(root_ancestors.second)
      expect(root_ancestors.first.association(:namespace_settings)).to be_loaded
    end

    it 'does not query when the policy reads the project, root ancestor and organization afterwards' do
      loaded = reload(items)

      described_class.new(loaded, user).execute

      expect do
        loaded.each do |item|
          item.organization
          item.project.project_setting
          item.project.root_ancestor.namespace_settings
        end
      end.not_to exceed_query_limit(0)
    end

    it 'preloads the organization of an item without a project' do
      loaded = reload([item_without_project])

      described_class.new(loaded, user).execute

      expect(loaded.first.association(:organization)).to be_loaded
      expect(loaded.first.project).to be_nil
    end

    context 'when on GitLab.com', :saas_gitlab_com_subscriptions, :request_store do
      before_all do
        create(:gitlab_subscription, :ultimate, namespace: group)
      end

      it 'preloads the plan of the root ancestor' do
        loaded = reload(items)

        described_class.new(loaded, user).execute

        expect { loaded.first.project.root_ancestor.actual_plan }.not_to exceed_query_limit(0)
      end
    end
  end
end
