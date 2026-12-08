# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::Catalog::GroupItemsFinder, feature_category: :ai_catalog_curation do
  include Ai::Catalog::TestHelpers

  before do
    enable_ai_catalog
  end

  it_behaves_like Ai::Catalog::BaseContainerItemsFinder do
    let(:container) { group }
    let(:owned_items) { [private_agent, private_third_party_flow, private_flow_of_sibling_project] }

    let(:expected_default_order) do
      [
        foundational_flow,
        restricted_agent_in_group,
        private_flow_of_sibling_project,
        public_flow_of_sibling_project,
        public_flow_of_other_project,
        private_third_party_flow,
        private_agent,
        public_flow,
        public_flow_of_other_org
      ]
    end

    before_all do
      group.add_developer(user)
    end

    it 'returns readable private items only from projects in the group' do
      is_expected.to include(private_agent, private_third_party_flow, private_flow_of_sibling_project)
      is_expected.not_to include(private_flow_of_other_project, deleted_flow)
    end

    context 'when the user cannot read some private items' do
      let_it_be(:limited_user) { create(:user, guest_of: project) }

      subject(:results) { described_class.new(limited_user, group, params: params).execute }

      before do
        # Group developers inherit access to every project, so isolate project visibility from group authorization.
        stub_ability(limited_user, group,
          read_ai_catalog_item: true, read_ai_catalog_flow: true, read_ai_catalog_third_party_flow: true)
      end

      shared_examples 'filters unreadable private items' do
        it 'returns private items only from projects where the user has at least the minimum role' do
          is_expected.to include(private_agent, private_third_party_flow)
          is_expected.not_to include(private_flow_of_sibling_project, private_flow_of_other_project)
        end
      end

      it_behaves_like 'filters unreadable private items'

      context 'with an explicit sort' do
        let(:params) { { sort: :star_count_desc } }

        it_behaves_like 'filters unreadable private items'
      end
    end

    context 'with items owned by a project in a subgroup' do
      let_it_be(:subgroup) { create(:group, parent: group) }
      let_it_be(:subgroup_project) { create(:project, group: subgroup) }
      let_it_be(:public_flow_of_subgroup_project) { create(:ai_catalog_flow, :public, project: subgroup_project) }
      let_it_be(:restricted_agent_of_subgroup_project) do
        create(:ai_catalog_agent, :restricted, project: subgroup_project)
      end

      let_it_be(:private_agent_of_subgroup_project) do
        create(:ai_catalog_agent, :private, project: subgroup_project)
      end

      it 'returns public, restricted and readable private items of the subgroup project' do
        is_expected.to include(
          public_flow_of_subgroup_project, restricted_agent_of_subgroup_project, private_agent_of_subgroup_project
        )
      end

      context 'when querying the subgroup' do
        subject(:results) { described_class.new(user, subgroup, params: params).execute }

        let_it_be(:sibling_subgroup) { create(:group, parent: group) }
        let_it_be(:sibling_subgroup_project) { create(:project, group: sibling_subgroup) }
        let_it_be(:private_agent_of_sibling_subgroup) do
          create(:ai_catalog_agent, :private, project: sibling_subgroup_project)
        end

        it 'returns private items only from the queried subtree' do
          is_expected.to include(private_agent_of_subgroup_project)
          is_expected.not_to include(private_agent, private_agent_of_sibling_subgroup, private_flow_of_other_project)
        end
      end
    end

    context 'when searching private items' do
      let(:params) { { search: 'triage' } }

      let_it_be(:private_agent_with_matching_name) do
        create(:ai_catalog_agent, :private, name: 'Autotriager', project: project)
      end

      let_it_be(:private_flow_with_matching_description) do
        create(:ai_catalog_flow, :private, description: 'Flow to triage issues', project: sibling_project)
      end

      it 'returns private items matching the name or description' do
        is_expected.to contain_exactly(private_agent_with_matching_name, private_flow_with_matching_description)
      end
    end

    context 'when user is a reporter of the group' do
      let_it_be(:reporter) { create(:user, reporter_of: group) }

      subject(:results) { described_class.new(reporter, group, params: params).execute }

      it { is_expected.to be_empty }
    end

    context 'when user is a guest of the group' do
      let_it_be(:guest) { create(:user, guest_of: group) }

      subject(:results) { described_class.new(guest, group, params: params).execute }

      it { is_expected.to be_empty }
    end

    context 'when filtering by `enabled_by`' do
      let_it_be(:subgroup) { create(:group, parent: group) }
      let_it_be(:subgroup_project) { create(:project, group: subgroup) }

      let(:inherited_items) { [public_flow_of_sibling_project] }
      let(:project_direct_items) { [public_flow, restricted_agent_in_group, private_agent] }
      let(:not_enabled_items) do
        [
          foundational_flow, public_flow_of_other_project, public_flow_of_other_org, private_third_party_flow,
          private_flow_of_sibling_project
        ]
      end

      before_all do
        create(:ai_catalog_item_consumer, :inheritance, group: group, item: public_flow_of_sibling_project)

        # Enabled in projects: the group's configuration has configurations in projects as children.
        flow_group_consumer = create(:ai_catalog_item_consumer, group: group, item: public_flow)
        create(:ai_catalog_item_consumer, project: sibling_project, item: public_flow,
          parent_item_consumer: flow_group_consumer)

        agent_group_consumer = create(:ai_catalog_item_consumer, group: group, item: restricted_agent_in_group)
        create(:ai_catalog_item_consumer, project: subgroup_project, item: restricted_agent_in_group,
          parent_item_consumer: agent_group_consumer)

        private_group_consumer = create(:ai_catalog_item_consumer, group: group, item: private_agent)
        create(:ai_catalog_item_consumer, project: project, item: private_agent,
          parent_item_consumer: private_group_consumer)

        # Not enabled: a group configuration without children, a disabled inheritance configuration,
        # and a project configuration that isn't a child of a group configuration.
        create(:ai_catalog_item_consumer, group: group, item: foundational_flow)
        create(
          :ai_catalog_item_consumer, :inheritance, group: group, item: public_flow_of_other_project, enabled: false
        )
        create(:ai_catalog_item_consumer, project: project, item: public_flow_of_other_project)
      end

      context 'when `enabled_by` is empty' do
        let(:params) { { enabled_by: [] } }

        it 'does not filter the items' do
          is_expected.to match_array(expected_items)
        end
      end

      context 'when `enabled_by` is `inheritance`' do
        let(:params) { { enabled_by: [:inheritance] } }

        it 'returns items enabled through group inheritance' do
          is_expected.to match_array(inherited_items)
        end

        context 'when the finder is for a subgroup' do
          subject(:results) { described_class.new(user, subgroup, params: params).execute }

          before_all do
            build(:ai_catalog_item_consumer, :inheritance, group: subgroup, item: public_flow)
              .save!(validate: false)
          end

          it { is_expected.to be_empty }
        end

        context 'when the ai_catalog_group_inherited_consumers feature flag is disabled' do
          before do
            stub_feature_flags(ai_catalog_group_inherited_consumers: false)
          end

          it { is_expected.to be_empty }
        end
      end

      context 'when `enabled_by` is `project_direct`' do
        let(:params) { { enabled_by: [:project_direct] } }

        it "returns items whose group configuration is used by a project, including in a subgroup's project" do
          is_expected.to match_array(project_direct_items)
        end

        context 'when the finder is for a subgroup' do
          subject(:results) { described_class.new(user, subgroup, params: params).execute }

          it 'returns no items, as only top-level groups have configurations' do
            is_expected.to be_empty
          end
        end
      end

      context 'when `enabled_by` is `inheritance` and `project_direct`' do
        let(:params) { { enabled_by: %w[inheritance project_direct] } }

        it 'returns items enabled by either kind' do
          is_expected.to match_array(inherited_items + project_direct_items)
        end

        context 'when the ai_catalog_group_inherited_consumers feature flag is disabled' do
          before do
            stub_feature_flags(ai_catalog_group_inherited_consumers: false)
          end

          it 'returns items enabled directly in projects' do
            is_expected.to match_array(project_direct_items)
          end
        end
      end

      context 'when `enabled_by` is `none`' do
        let(:params) { { enabled_by: [:none] } }

        it 'returns items that are not enabled in any way' do
          is_expected.to match_array(not_enabled_items)
        end

        context 'when the ai_catalog_group_inherited_consumers feature flag is disabled' do
          before do
            stub_feature_flags(ai_catalog_group_inherited_consumers: false)
          end

          it 'returns items that are not enabled in a project' do
            is_expected.to match_array(not_enabled_items + inherited_items)
          end
        end

        context 'when the finder is for a subgroup' do
          subject(:results) { described_class.new(user, subgroup, params: params).execute }

          it 'returns available items, as nothing is enabled in a subgroup' do
            is_expected.to match_array(available_items)
          end
        end
      end

      context 'when `enabled_by` is `none` and `inheritance`' do
        let(:params) { { enabled_by: [:none, :inheritance] } }

        it 'returns items that are not enabled, or enabled through group inheritance' do
          is_expected.to match_array(not_enabled_items + inherited_items)
        end

        context 'when the ai_catalog_group_inherited_consumers feature flag is disabled' do
          before do
            stub_feature_flags(ai_catalog_group_inherited_consumers: false)
          end

          it 'returns items that are not enabled in a project' do
            is_expected.to match_array(not_enabled_items + inherited_items)
          end
        end
      end

      context 'when `enabled_by` is `none` and `project_direct`' do
        let(:params) { { enabled_by: %w[none project_direct] } }

        it 'returns items that are not enabled, or enabled in projects' do
          is_expected.to match_array(not_enabled_items + project_direct_items)
        end
      end

      context 'when `enabled_by` is `none`, `inheritance` and `project_direct`' do
        let(:params) { { enabled_by: [:none, :inheritance, :project_direct] } }

        it 'returns all items' do
          is_expected.to match_array(expected_items)
        end
      end

      context 'when `enabled_by` contains an unsupported kind' do
        let(:params) { { enabled_by: [:direct, :inheritance] } }

        it 'ignores the unsupported kind' do
          is_expected.to match_array(inherited_items)
        end

        context 'when it only contains unsupported kinds' do
          let(:params) { { enabled_by: [:direct] } }

          it { is_expected.to be_empty }
        end

        context 'when it is combined with `none`' do
          let(:params) { { enabled_by: [:none, :direct] } }

          it 'returns items that are not enabled in any way' do
            is_expected.to match_array(not_enabled_items)
          end
        end
      end
    end

    context 'with a software factory item of a project in the group' do
      let_it_be(:software_factory) { create(:ai_catalog_software_factory, :restricted, project: project) }

      context 'when the flag is enabled only for the group' do
        before do
          stub_feature_flags(ai_catalog_dap_factories: group)
        end

        it 'hides it, because the flag is rolled out per project' do
          is_expected.to match_array(expected_items)
        end
      end

      context 'when the flag is enabled only for the factory project' do
        before do
          stub_feature_flags(ai_catalog_dap_factories: project)
        end

        it 'hides it, because the group list checks the flag for the whole instance' do
          is_expected.to match_array(expected_items)
        end
      end
    end
  end
end
