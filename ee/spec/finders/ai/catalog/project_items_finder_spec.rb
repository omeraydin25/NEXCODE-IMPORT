# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::Catalog::ProjectItemsFinder, feature_category: :ai_catalog_curation do
  include Ai::Catalog::TestHelpers

  before do
    enable_ai_catalog
  end

  it_behaves_like Ai::Catalog::BaseContainerItemsFinder do
    let(:container) { project }
    let(:owned_items) { [public_flow, private_agent, private_third_party_flow] }

    let(:expected_default_order) do
      [
        foundational_flow,
        restricted_agent_in_group,
        public_flow_of_sibling_project,
        public_flow_of_other_project,
        private_third_party_flow,
        private_agent,
        public_flow,
        public_flow_of_other_org
      ]
    end

    context 'when `managed` param is `true`' do
      let(:params) { { managed: true } }

      it 'returns items that are not deleted and belong to the project' do
        is_expected.to contain_exactly(public_flow, private_agent, private_third_party_flow)
      end

      it 'returns items ordered by id desc' do
        is_expected.to eq([private_third_party_flow, private_agent, public_flow])
      end
    end

    context 'when `managed` param is `false`' do
      let(:params) { { managed: false } }

      it 'returns every item the project can enable' do
        is_expected.to match_array(expected_items)
      end
    end

    context 'when the project is in a personal namespace' do
      let(:container) { other_project }

      it 'returns owned items, public items and foundational items, but no restricted items from other projects' do
        is_expected.to match_array([
          private_flow_of_other_project,
          public_flow_of_other_project,
          restricted_agent_outside_group,
          foundational_flow,
          public_flow_of_sibling_project,
          public_flow_of_other_org,
          public_flow
        ])
      end
    end

    context 'when filtering by `enabled_by`' do
      let(:direct_items) { [private_agent, public_flow_of_other_project] }
      let(:inherited_items) { [public_flow_of_sibling_project] }
      let(:params) { { enabled_by: enabled_by } }

      before_all do
        create(:ai_catalog_item_consumer, project: project, item: private_agent)
        create(:ai_catalog_item_consumer, project: project, item: public_flow_of_other_project)
        create(:ai_catalog_item_consumer, project: project, item: restricted_agent_in_group, enabled: false)
        create(:ai_catalog_item_consumer, project: sibling_project, item: public_flow)
        create(:ai_catalog_item_consumer, :inheritance, group: group, item: public_flow_of_sibling_project)
        create(:ai_catalog_item_consumer, :inheritance, group: group, item: foundational_flow, enabled: false)
      end

      context 'when `enabled_by` is empty' do
        let(:enabled_by) { [] }

        it 'does not filter the items' do
          is_expected.to match_array(expected_items)
        end
      end

      context 'when `enabled_by` is `direct`' do
        let(:enabled_by) { [:direct] }

        it 'returns items enabled directly in the project' do
          is_expected.to match_array(direct_items)
        end

        context 'when `managed` param is `true`' do
          let(:params) { { managed: true, enabled_by: enabled_by } }

          it 'returns items managed by the project and enabled directly in it' do
            is_expected.to contain_exactly(private_agent)
          end
        end
      end

      context 'when `enabled_by` is `group_inheritance`' do
        let(:enabled_by) { [:group_inheritance] }

        it 'returns items enabled through inheritance from the top-level group' do
          is_expected.to match_array(inherited_items)
        end

        context 'when the ai_catalog_group_inherited_consumers feature flag is disabled' do
          before do
            stub_feature_flags(ai_catalog_group_inherited_consumers: false)
          end

          it { is_expected.to be_empty }
        end

        context 'when the project is in a personal namespace' do
          let(:container) { other_project }

          before_all do
            build(:ai_catalog_item_consumer, :inheritance, group_id: other_project.namespace_id, item: public_flow)
              .save!(validate: false)
          end

          it { is_expected.to be_empty }
        end
      end

      context 'when `enabled_by` is `direct` and `group_inheritance`' do
        let(:enabled_by) { %w[direct group_inheritance] }

        it 'returns items enabled by either kind' do
          is_expected.to match_array(direct_items + inherited_items)
        end

        context 'when the ai_catalog_group_inherited_consumers feature flag is disabled' do
          before do
            stub_feature_flags(ai_catalog_group_inherited_consumers: false)
          end

          it 'returns items enabled directly in the project' do
            is_expected.to match_array(direct_items)
          end
        end
      end

      context 'when `enabled_by` is `none`' do
        let(:enabled_by) { [:none] }

        it 'returns items not enabled in any way, including disabled configurations' do
          is_expected.to match_array(expected_items - direct_items - inherited_items)
        end

        context 'when the ai_catalog_group_inherited_consumers feature flag is disabled' do
          before do
            stub_feature_flags(ai_catalog_group_inherited_consumers: false)
          end

          it 'also returns items enabled through group inheritance' do
            is_expected.to match_array(expected_items - direct_items)
          end
        end
      end

      context 'when `enabled_by` is `none` and `group_inheritance`' do
        let(:enabled_by) { %i[none group_inheritance] }

        it 'returns items not enabled directly in the project' do
          is_expected.to match_array(expected_items - direct_items)
        end
      end

      context 'when `enabled_by` is `none`, `direct` and `group_inheritance`' do
        let(:enabled_by) { %i[none direct group_inheritance] }

        it 'does not filter the items' do
          is_expected.to match_array(expected_items)
        end
      end

      context 'when `enabled_by` only contains unsupported kinds' do
        let(:enabled_by) { [:inheritance] }

        it { is_expected.to be_empty }
      end
    end

    context 'with a software factory item of the project' do
      let_it_be(:software_factory) { create(:ai_catalog_software_factory, :restricted, project: project) }

      context 'when the flag is enabled only for the project' do
        before do
          stub_feature_flags(ai_catalog_dap_factories: project)
        end

        it 'returns it' do
          is_expected.to include(software_factory)
        end
      end
    end
  end
end
