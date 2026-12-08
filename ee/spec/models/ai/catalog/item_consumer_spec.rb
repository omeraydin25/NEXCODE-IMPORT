# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::Catalog::ItemConsumer, feature_category: :ai_catalog_curation do
  include Ai::Catalog::TestHelpers

  describe 'associations' do
    it { is_expected.to belong_to(:item).required }

    it { is_expected.to belong_to(:group).optional }
    it { is_expected.to belong_to(:project).optional }
    it { is_expected.to belong_to(:service_account).optional }
    it { is_expected.to belong_to(:parent_item_consumer).optional }

    it { is_expected.to have_one(:flow_trigger).optional }

    it 'has the triggers it manages as a factory' do
      is_expected.to have_many(:factory_managed_triggers).class_name('Ai::FlowTrigger')
        .with_foreign_key(:factory_consumer_id).inverse_of(:factory_consumer)
    end

    it { is_expected.to accept_nested_attributes_for(:flow_trigger) }

    it 'deletes only its own managed triggers when it is deleted', :aggregate_failures do
      project = create(:project)
      other_project = create(:project)
      factory = create(:ai_catalog_item_consumer, :for_software_factory, project: project)
      other_factory = create(:ai_catalog_item_consumer, :for_software_factory, project: other_project)
      managed = create(:ai_flow_trigger, project: project, factory_consumer: factory, factory_key: 'build',
        factory_definition_version: 1)
      other_managed = create(:ai_flow_trigger, project: other_project, factory_consumer: other_factory,
        factory_key: 'build', factory_definition_version: 1)

      factory.destroy!

      expect(Ai::FlowTrigger.find_by(id: managed.id)).to be_nil
      expect(other_managed.reload).to be_present
    end
  end

  describe 'validations' do
    describe 'variables limit' do
      let(:limit) { ::Ai::Catalog::ItemConsumerVariable::MAX_VARIABLES_PER_CONSUMER }

      def variables_attributes(count)
        Array.new(count) { |i| { key: "NEW_RECORD_#{i}", value: 'secret-value-1' } }
      end

      it 'rejects a new consumer created with more variables than the limit' do
        consumer = build(:ai_catalog_item_consumer, :for_flow, variables_attributes: variables_attributes(limit + 1))

        expect(consumer).not_to be_valid
        expect(consumer.errors[:variables]).to include("cannot be more than #{limit} per flow")
      end

      it 'accepts a new consumer created with variables up to the limit' do
        consumer = build(:ai_catalog_item_consumer, :for_flow, project: create(:project),
          variables_attributes: variables_attributes(limit))

        expect(consumer).to be_valid
      end
    end

    it { is_expected.to validate_inclusion_of(:enabled).in_array([true, false]) }
    it { is_expected.to validate_inclusion_of(:locked).in_array([true, false]) }

    it { is_expected.to validate_length_of(:pinned_version_prefix).is_at_most(50) }

    describe 'pinned_version_prefix format' do
      it { is_expected.to allow_value(nil).for(:pinned_version_prefix) }
      it { is_expected.to allow_value('1.0.0').for(:pinned_version_prefix) }
      it { is_expected.to allow_value('1.2.3').for(:pinned_version_prefix) }
      it { is_expected.to allow_value('10.0.0').for(:pinned_version_prefix) }
      it { is_expected.to allow_value('1.10.10').for(:pinned_version_prefix) }
      it { is_expected.to allow_value('9.99.99').for(:pinned_version_prefix) }
      it { is_expected.to allow_value('100.0.0').for(:pinned_version_prefix) }

      it { is_expected.not_to allow_value('').for(:pinned_version_prefix) }
      it { is_expected.not_to allow_value('0.0.0').for(:pinned_version_prefix) }
      it { is_expected.not_to allow_value('0.1.2').for(:pinned_version_prefix) }
      it { is_expected.not_to allow_value('1').for(:pinned_version_prefix) }
      it { is_expected.not_to allow_value('1.2').for(:pinned_version_prefix) }
      it { is_expected.not_to allow_value('1.2.3.4').for(:pinned_version_prefix) }
      it { is_expected.not_to allow_value('01.2.3').for(:pinned_version_prefix) }
      it { is_expected.not_to allow_value('1.01.2').for(:pinned_version_prefix) }
      it { is_expected.not_to allow_value('1.2.03').for(:pinned_version_prefix) }
      it { is_expected.not_to allow_value('v1.2.3').for(:pinned_version_prefix) }
      it { is_expected.not_to allow_value('1.2.3-beta').for(:pinned_version_prefix) }
      it { is_expected.not_to allow_value('a.b.c').for(:pinned_version_prefix) }
      it { is_expected.not_to allow_value(' 1.2.3').for(:pinned_version_prefix) }
      it { is_expected.not_to allow_value('1.2.3 ').for(:pinned_version_prefix) }

      it 'uses the expected error message when format is invalid' do
        item_consumer = build(:ai_catalog_item_consumer, pinned_version_prefix: 'invalid')

        expect(item_consumer).not_to be_valid
        expect(item_consumer.errors[:pinned_version_prefix]).to include('must be in the format "n.n.n"')
      end
    end

    it 'uniqueness of service account' do
      group = create(:group)
      service_account = create(:service_account, provisioned_by_group: group)
      item_consumer = create(:ai_catalog_item_consumer, :for_flow, group:, service_account:)

      expect(item_consumer).to validate_uniqueness_of(:service_account).allow_nil
    end

    describe 'uniqueness of item for group' do
      let_it_be(:group) { create(:group) }
      let_it_be(:existing_consumer) { create(:ai_catalog_item_consumer, group: group) }

      it 'is invalid when the same item is already configured for the group' do
        duplicate = build(:ai_catalog_item_consumer, group: group, item: existing_consumer.item)

        expect(duplicate).not_to be_valid
        expect(duplicate.errors[:base]).to include('Agent or flow already enabled')
      end

      it 'is valid when the item is configured for a different group' do
        other_consumer = build(:ai_catalog_item_consumer, group: create(:group), item: existing_consumer.item)

        expect(other_consumer).to be_valid
      end
    end

    describe 'uniqueness of item for project' do
      let_it_be(:project) { create(:project) }
      let_it_be(:existing_consumer) { create(:ai_catalog_item_consumer, project: project) }

      it 'is invalid when the same item is already configured for the project' do
        duplicate = build(:ai_catalog_item_consumer, project: project, item: existing_consumer.item)

        expect(duplicate).not_to be_valid
        expect(duplicate.errors[:base]).to include('Agent or flow already enabled')
      end

      it 'is valid when the item is configured for a different project' do
        other_consumer = build(:ai_catalog_item_consumer, project: create(:project), item: existing_consumer.item)

        expect(other_consumer).to be_valid
      end
    end

    describe 'one software_factory per project' do
      let_it_be(:project) { create(:project, :in_group) }
      let_it_be(:existing_consumer) { create(:ai_catalog_item_consumer, :for_software_factory, project: project) }
      let_it_be(:other_factory) do
        create(:ai_catalog_software_factory, :restricted, project: create(:project, group: project.group))
      end

      it 'is invalid when the project already has a different software_factory', :aggregate_failures do
        consumer = build(:ai_catalog_item_consumer, project: project, item: other_factory)

        expect(consumer).not_to be_valid
        expect(consumer.errors[:base]).to contain_exactly('Only one Software Factory can be enabled in a project')
      end

      it 'reports only the duplicate error for the same software_factory', :aggregate_failures do
        consumer = build(:ai_catalog_item_consumer, project: project, item: existing_consumer.item)

        expect(consumer).not_to be_valid
        expect(consumer.errors[:base]).to contain_exactly('Agent or flow already enabled')
      end

      it 'is valid for a software_factory in another project' do
        expect(build(:ai_catalog_item_consumer, project: create(:project, group: project.group), item: other_factory))
          .to be_valid
      end

      it 'is valid for another item type in the same project' do
        expect(build(:ai_catalog_item_consumer, project: project)).to be_valid
      end

      it 'keeps the existing software_factory consumer valid' do
        expect(existing_consumer).to be_valid
      end

      it 'is enforced by the database when validations are skipped' do
        consumer = build(:ai_catalog_item_consumer, project: project, item: other_factory)

        expect { consumer.save!(validate: false) }.to raise_error(ActiveRecord::RecordNotUnique)
      end
    end

    describe 'uniqueness of item for group scoped by kind' do
      let_it_be(:group) { create(:group) }
      let_it_be(:item) { create(:ai_catalog_flow, :public) }

      it 'is invalid for an inheritance record when a direct record exists for the same item' do
        create(:ai_catalog_item_consumer, group: group, item: item)

        duplicate = build(:ai_catalog_item_consumer, :inheritance, group: group, item: item)

        expect(duplicate).not_to be_valid
        expect(duplicate.errors[:base]).to include('Agent or flow already enabled')
      end

      it 'is invalid for a direct record when an inheritance record exists for the same item' do
        create(:ai_catalog_item_consumer, :inheritance, group: group, item: item)

        duplicate = build(:ai_catalog_item_consumer, group: group, item: item)

        expect(duplicate).not_to be_valid
        expect(duplicate.errors[:base]).to include('Agent or flow already enabled')
      end

      it 'is invalid for another inheritance record on the same item' do
        create(:ai_catalog_item_consumer, :inheritance, group: group, item: item)

        duplicate = build(:ai_catalog_item_consumer, :inheritance, group: group, item: item)

        expect(duplicate).not_to be_valid
        expect(duplicate.errors[:base]).to include('Agent or flow already enabled')
      end
    end

    describe 'kind' do
      it { is_expected.to define_enum_for(:kind).with_values(direct: 0, inheritance: 1).validating }

      it 'is immutable after create' do
        item_consumer = create(:ai_catalog_item_consumer, :inheritance)

        item_consumer.kind = :direct

        expect(item_consumer).not_to be_valid
        expect(item_consumer.errors[:kind]).to include('cannot be changed')
      end

      it 'allows updating other attributes without changing kind' do
        item_consumer = create(:ai_catalog_item_consumer, :inheritance)

        item_consumer.enabled = !item_consumer.enabled

        expect(item_consumer).to be_valid
      end
    end

    describe 'inheritance requires a top-level group' do
      it 'is invalid for a subgroup' do
        top_level_group = create(:group)
        subgroup = create(:group, parent: top_level_group)

        item_consumer = build(:ai_catalog_item_consumer, :inheritance, group: subgroup)

        expect(item_consumer).not_to be_valid
        expect(item_consumer.errors[:base]).to include('Inheritance is only supported for a top-level group')
      end

      it 'is valid for a top-level group' do
        item_consumer = build(:ai_catalog_item_consumer, :inheritance)

        expect(item_consumer).to be_valid
      end
    end

    describe 'inheritance item visibility' do
      it 'is invalid when the item is private' do
        item_consumer = build(:ai_catalog_item_consumer, :inheritance, item: create(:ai_catalog_flow))

        expect(item_consumer).not_to be_valid
        expect(item_consumer.errors[:item]).to include('cannot be inherited because it is private')
      end

      it 'is valid when the item is public' do
        item_consumer = build(:ai_catalog_item_consumer, :inheritance, item: create(:ai_catalog_flow, :public))

        expect(item_consumer).to be_valid
      end
    end

    context 'when item is an agent' do
      subject(:item) { build(:ai_catalog_item_consumer, :for_agent) }

      it { is_expected.to validate_absence_of(:service_account) }
    end

    context 'when item is a flow' do
      subject(:item) { build(:ai_catalog_item_consumer, :for_flow) }

      it { is_expected.not_to validate_absence_of(:service_account) }
    end

    context 'when item is a third party flow' do
      subject(:item) { build(:ai_catalog_item_consumer, :for_third_party_flow) }

      it { is_expected.not_to validate_absence_of(:service_account) }
    end

    describe '#validate_item_privacy_allowed' do
      let_it_be(:top_level_group) { create(:group) }
      let_it_be(:group) { create(:group, parent: top_level_group) }
      let_it_be(:project) { create(:project, group: group) }

      context 'when item consumer belongs to project' do
        subject(:item_consumer) { build(:ai_catalog_item_consumer, project: project, item: item) }

        context 'when item is public' do
          let(:item) { create(:ai_catalog_flow, :public, project: project) }

          it { is_expected.to be_valid }
        end

        context 'when item is private, and belongs to same project as item consumer project' do
          let(:item) { create(:ai_catalog_flow, project: project) }

          it { is_expected.to be_valid }
        end

        context 'when item is private, and belongs a different project to item consumer' do
          let(:item) { create(:ai_catalog_flow, project: create(:project)) }

          it 'is invalid' do
            is_expected.not_to be_valid
            expect(item_consumer.errors[:item]).to include('is private in another project')
          end

          context 'when item consumer is not changing its item attribute' do
            before do
              item_consumer.save!(validate: false)
            end

            it { is_expected.to be_valid }
          end
        end
      end

      context 'when item consumer belongs to group' do
        subject(:item_consumer) { build(:ai_catalog_item_consumer, group:, item:) }

        context 'when item is public' do
          let(:item) { create(:ai_catalog_flow, :public, project: project) }

          it { is_expected.to be_valid }
        end

        context 'when item is private' do
          let(:item) { create(:ai_catalog_flow, project: project) }

          it { is_expected.not_to be_valid }

          context 'when group is the top-level group of the item project' do
            subject(:item_consumer) { build(:ai_catalog_item_consumer, group: top_level_group, item: item) }

            it { is_expected.to be_valid }
          end
        end
      end

      context 'when item is restricted' do
        let_it_be(:sibling_project) { create(:project, group: group) }
        let_it_be(:outside_project) { create(:project) }
        let_it_be(:outside_group) { create(:group) }
        let_it_be(:item) { create(:ai_catalog_agent, :restricted, project: project) }

        context 'when consumer project is in the same TLG' do
          subject(:item_consumer) { build(:ai_catalog_item_consumer, project: sibling_project, item: item) }

          it { is_expected.to be_valid }
        end

        context 'when consumer project is the same project as the item' do
          subject(:item_consumer) { build(:ai_catalog_item_consumer, project: item.project, item: item) }

          it { is_expected.to be_valid }
        end

        context 'when consumer project is outside the TLG' do
          subject(:item_consumer) { build(:ai_catalog_item_consumer, project: outside_project, item: item) }

          it 'is invalid with the restricted error message' do
            is_expected.not_to be_valid
            expect(item_consumer.errors[:item]).to include(
              "is restricted and cannot be used outside the owning project's top-level group"
            )
          end
        end

        context 'when consumer group is in the same TLG' do
          subject(:item_consumer) { build(:ai_catalog_item_consumer, group: group, item: item) }

          it { is_expected.to be_valid }
        end

        context 'when consumer group is the top-level group of the item project' do
          subject(:item_consumer) { build(:ai_catalog_item_consumer, group: top_level_group, item: item) }

          it { is_expected.to be_valid }
        end

        context 'when consumer group is outside the TLG' do
          subject(:item_consumer) { build(:ai_catalog_item_consumer, group: outside_group, item: item) }

          it 'is invalid with the restricted error message' do
            is_expected.not_to be_valid
            expect(item_consumer.errors[:item]).to include(
              "is restricted and cannot be used outside the owning project's top-level group"
            )
          end
        end
      end
    end

    describe '#validate_item_allowed_by_namespace_restriction' do
      let_it_be_with_reload(:top_level_group) { create(:group) }
      let_it_be(:other_group) { create(:group) }
      let_it_be(:project) { create(:project, group: top_level_group) }
      let_it_be(:external_project) { create(:project, group: other_group) }

      subject(:item_consumer) { build(:ai_catalog_item_consumer, project: project, item: item) }

      context 'when restriction is enabled on the top-level group' do
        before do
          top_level_group.ai_settings.update!(ai_catalog_restricted_to_group_hierarchy: true)
        end

        context 'when item is owned within the top-level group hierarchy' do
          let(:item) { create(:ai_catalog_flow, :public, project: project) }

          it { is_expected.to be_valid }
        end

        context 'when item is foundational' do
          let(:item) do
            create(:ai_catalog_flow, :public, foundational_flow_reference: 'code_review/v1')
          end

          it { is_expected.to be_valid }
        end

        context 'when item is owned outside the top-level group hierarchy' do
          let(:item) { create(:ai_catalog_flow, :public, project: external_project) }

          it 'is invalid' do
            expect(item_consumer).not_to be_valid
            expect(item_consumer.errors[:item])
              .to include(
                'cannot be enabled because your top-level group settings block enabling items outside of its hierarchy'
              )
          end

          context 'when item consumer is not changing its item attribute' do
            before do
              item_consumer.save!(validate: false)
            end

            it { is_expected.to be_valid }
          end

          context 'when restriction is disabled on the top-level group' do
            before do
              top_level_group.ai_settings.update!(ai_catalog_restricted_to_group_hierarchy: false)
            end

            it { is_expected.to be_valid }
          end
        end
      end
    end

    describe 'item and item_consumer organization checks' do
      let_it_be(:default_organization) { create(:organization) }
      let_it_be(:different_organization) { create(:organization) }

      let_it_be(:project_with_different_org) { build(:project, organization: different_organization) }
      let_it_be(:group_with_different_org) { build(:group, organization: different_organization) }

      let_it_be(:project_with_default_org) { build(:project, organization: default_organization) }
      let_it_be(:group_with_default_org) { build(:group, organization: default_organization) }

      let_it_be_with_reload(:item) { create(:ai_catalog_item, organization: default_organization) }

      where(:organization, :project, :group, :expected_validity) do
        [
          [nil, ref(:project_with_default_org), nil, true],
          [nil, nil, ref(:group_with_default_org), true],
          [nil, ref(:project_with_different_org), nil, false],
          [nil, nil, ref(:group_with_different_org), false]
        ]
      end

      with_them do
        subject(:item_consumer) { build(:ai_catalog_item_consumer, group:, project:, item:) }

        it 'validates they belong to the same organization' do
          expect(item_consumer.valid?).to eq(expected_validity)

          unless expected_validity
            expect(item_consumer.errors[:item]).to include("must be enabled in the same organization")
          end
        end
      end
    end

    describe '#validate_exactly_one_sharding_key_present' do
      let(:group_stub) { build_stubbed(:group) }
      let(:project_stub) { build_stubbed(:project) }

      where(:case_name, :group, :project, :expected_validity) do
        [
          ['only group', ref(:group_stub), nil, true],
          ['only project', nil, ref(:project_stub), true],
          ['group and project', ref(:group_stub), ref(:project_stub), false],
          ['none', nil, nil, false]
        ]
      end

      with_them do
        it "validates correctly for #{params[:case_name]}" do
          setting = build(:ai_catalog_item_consumer,
            item: build_stubbed(:ai_catalog_item),
            group: group,
            project: project
          )

          expect(setting.valid?).to eq(expected_validity)

          if expected_validity
            expect(setting.errors[:base]).to be_empty
          else
            expect(setting.errors[:base]).to include(
              'An agent or flow can only be enabled once per group or project'
            )

            expect(setting.errors.full_messages)
              .to include('An agent or flow can only be enabled once per group or project')
          end
        end
      end
    end

    describe '#validate_service_account' do
      let_it_be(:top_level_group) { create(:group) }
      let_it_be(:parent_group) { create(:group, parent: top_level_group) }
      let_it_be(:service_account) { create(:user, :service_account) }
      let_it_be(:project) { create(:project, namespace: parent_group, developers: service_account) }
      let_it_be_with_reload(:item) { create(:ai_catalog_flow, :public, project: project) }
      let_it_be(:user_detail) { create(:user_detail, user: service_account, provisioned_by_group: top_level_group) }

      let_it_be(:other_group) { create(:group) }
      let_it_be(:other_group_service_account) { create(:user, :service_account) }
      let_it_be(:other_group_service_account_user_detail) do
        create(:user_detail, user: other_group_service_account, provisioned_by_group: other_group)
      end

      subject(:item_consumer) do
        build(:ai_catalog_item_consumer, group: top_level_group, item: item, service_account: service_account)
      end

      it { is_expected.to be_valid }

      context "when item consumer belongs to a group which isn't a top level group" do
        let_it_be(:group) { create(:group, parent: top_level_group, developers: service_account) }

        subject(:item_consumer) do
          build(:ai_catalog_item_consumer, group:, item:, service_account:)
        end

        it 'is invalid' do
          is_expected.not_to be_valid
          expect(item_consumer.errors[:service_account])
            .to include("can only be set when enabling an agent or flow for a top-level group")
        end
      end

      context 'when service account is not provided' do
        subject(:item_consumer) { build(:ai_catalog_item_consumer, project: project, item: item, service_account: nil) }

        it { is_expected.to be_valid }
      end

      context 'when creating a group item consumer without a service account' do
        subject(:item_consumer) do
          build(:ai_catalog_item_consumer, group: top_level_group, item: item, service_account: nil)
        end

        it 'is invalid', :aggregate_failures do
          is_expected.not_to be_valid
          expect(item_consumer.errors[:service_account]).to include("can't be blank")
        end
      end

      context 'when creating a group item consumer for a third party flow without a service account' do
        let(:third_party_flow_item) do
          create(:ai_catalog_third_party_flow, :public, project: project)
        end

        subject(:item_consumer) do
          build(:ai_catalog_item_consumer, group: top_level_group, item: third_party_flow_item, service_account: nil)
        end

        it 'is invalid', :aggregate_failures do
          is_expected.not_to be_valid
          expect(item_consumer.errors[:service_account]).to include("can't be blank")
        end
      end

      context 'when removing the service account from an existing group item consumer' do
        subject(:existing_item_consumer) { item_consumer }

        let(:item_consumer) do
          create(:ai_catalog_item_consumer, group: top_level_group, item: item, service_account: service_account)
        end

        before do
          item_consumer.service_account = nil
        end

        it { is_expected.to be_valid }
      end

      context 'when account is not a service account' do
        let_it_be(:regular_user) { create(:user) }

        subject(:item_consumer) do
          build(:ai_catalog_item_consumer, group: top_level_group, item: item, service_account: regular_user)
        end

        it 'is invalid' do
          is_expected.not_to be_valid
          expect(item_consumer.errors[:service_account]).to include('must be a service account')
        end
      end

      context 'when service account belongs to a different top-level group' do
        subject(:item_consumer) do
          build(
            :ai_catalog_item_consumer,
            group: top_level_group,
            item: item,
            service_account: other_group_service_account
          )
        end

        it 'is invalid' do
          is_expected.not_to be_valid
          expect(item_consumer.errors[:service_account])
            .to include('must be the same service account as the top-level group')
        end
      end
    end

    describe '#validate_parent_item_consumer' do
      let_it_be(:top_level_group) { create(:group) }
      let_it_be(:parent_group) { create(:group, parent: top_level_group) }
      let_it_be(:project) { create(:project, group: parent_group) }
      let_it_be_with_reload(:item) { create(:ai_catalog_item, :flow, :public) }
      let_it_be(:parent_item_consumer) do
        create(:ai_catalog_item_consumer, group: top_level_group, item: item)
      end

      let_it_be(:item_consumer_for_other_project) do
        create(:ai_catalog_item_consumer, project: create(:project), item: item)
      end

      let_it_be(:other_top_level_group) { create(:group) }
      let_it_be(:other_top_level_group_item_consumer) do
        create(:ai_catalog_item_consumer, group: other_top_level_group, item: item)
      end

      let_it_be(:parent_group_item_consumer) do
        create(:ai_catalog_item_consumer, group: parent_group, item: item)
      end

      let_it_be(:other_item) { create(:ai_catalog_item, :flow, :public) }
      let_it_be(:other_item_parent_item_consumer) do
        create(:ai_catalog_item_consumer, group: top_level_group, item: other_item)
      end

      let_it_be(:service_account) { create(:service_account) }

      subject(:item_consumer) { build(:ai_catalog_item_consumer, project:, item:, parent_item_consumer:) }

      it { is_expected.to be_valid }

      context 'when parent item consumer belongs to a different top-level group' do
        subject(:item_consumer) do
          build(
            :ai_catalog_item_consumer,
            project: project,
            item: item,
            parent_item_consumer: other_top_level_group_item_consumer
          )
        end

        it 'is invalid' do
          is_expected.not_to be_valid
          expect(item_consumer.errors[:parent_item_consumer])
            .to include("must belong to this project's top-level group")
        end
      end

      context 'when parent item consumer belongs to a group which is not a top-level group' do
        subject(:item_consumer) do
          build(
            :ai_catalog_item_consumer,
            project: project,
            item: item,
            parent_item_consumer: parent_group_item_consumer
          )
        end

        it 'is invalid' do
          is_expected.not_to be_valid
          expect(item_consumer.errors[:parent_item_consumer])
            .to include("must belong to this project's top-level group")
        end
      end

      context 'when parent item consumer does not belong to a group' do
        subject(:item_consumer) do
          build(
            :ai_catalog_item_consumer,
            project: project,
            item: item,
            parent_item_consumer: item_consumer_for_other_project
          )
        end

        it 'is invalid' do
          is_expected.not_to be_valid
          expect(item_consumer.errors[:parent_item_consumer])
            .to include("must belong to this project's top-level group")
        end
      end

      context 'when item consumer belongs to a group' do
        subject(:item_consumer) do
          build(:ai_catalog_item_consumer, group: parent_group, item: item, parent_item_consumer: parent_item_consumer)
        end

        it 'is invalid' do
          is_expected.not_to be_valid
          expect(item_consumer.errors[:parent_item_consumer])
            .to include('can only be set when enabling an agent or flow for a project')
        end
      end

      context 'when parent item consumer is for a different item' do
        subject(:item_consumer) do
          build(
            :ai_catalog_item_consumer,
            project: project,
            item: item,
            parent_item_consumer: other_item_parent_item_consumer
          )
        end

        it 'is invalid', :aggregate_failures do
          is_expected.not_to be_valid
          expect(item_consumer.errors[:parent_item_consumer]).to include('must be for the same item')
        end
      end
    end
  end

  describe '.group_consumer_service_account_ids' do
    let_it_be(:group) { create(:group) }
    let_it_be(:other_group) { create(:group) }
    let_it_be(:project) { create(:project, namespace: group) }
    let_it_be(:item) { create(:ai_catalog_item, :flow) }
    let_it_be(:other_item) { create(:ai_catalog_item, :flow) }

    let_it_be(:direct_consumer) { create(:ai_catalog_item_consumer, item: item, group: group) }
    let_it_be(:other_group_consumer) { create(:ai_catalog_item_consumer, item: item, group: other_group) }

    before_all do
      create(:ai_catalog_item_consumer, item: other_item, group: group)
      create(:ai_catalog_item_consumer, :inheritance, group: group)
      create(:ai_catalog_item_consumer, item: item, project: project, parent_item_consumer: direct_consumer)
    end

    it "returns the service accounts of the group's direct consumers of the items" do
      expect(described_class.group_consumer_service_account_ids(group, [item.id])).to contain_exactly(
        direct_consumer.service_account_id
      )
    end

    it 'accepts several group IDs' do
      service_account_ids = described_class.group_consumer_service_account_ids([group.id, other_group.id], [item.id])

      expect(service_account_ids).to contain_exactly(
        direct_consumer.service_account_id, other_group_consumer.service_account_id
      )
    end
  end

  describe '#software_factory' do
    it 'is true for a software_factory item' do
      expect(create(:ai_catalog_item_consumer, :for_software_factory)).to be_software_factory
    end

    it 'is false for other item types, even when passed' do
      expect(create(:ai_catalog_item_consumer, software_factory: true)).not_to be_software_factory
    end

    it 'is set when validations are skipped' do
      consumer = build(:ai_catalog_item_consumer, :for_software_factory, project: create(:project, :in_group))
      consumer.save!(validate: false)

      expect(consumer.reload).to be_software_factory
    end
  end

  describe '.enabled_software_factory_for' do
    let_it_be(:project) { create(:project, :in_group) }
    let_it_be_with_reload(:consumer) { create(:ai_catalog_item_consumer, :for_software_factory, project: project) }

    before_all do
      create(:ai_catalog_item_consumer, project: project, item: create(:ai_catalog_flow, project: project))
    end

    it 'returns the enabled Software Factory consumer of the project' do
      expect(described_class.enabled_software_factory_for(project)).to eq(consumer)
    end

    it 'returns nil when the consumer is not enabled' do
      consumer.update!(enabled: false)

      expect(described_class.enabled_software_factory_for(project)).to be_nil
    end
  end

  describe '.service_account_needed_for_project?' do
    let_it_be(:group) { create(:group) }
    let_it_be(:service_account) { create(:service_account, provisioned_by_group: group) }

    let_it_be(:project_with_consumer) { create(:project, namespace: group, developers: service_account) }
    let_it_be(:project_without_consumer_for_flow) { create(:project, namespace: group, developers: service_account) }

    let_it_be(:parent_item_consumer) { create(:ai_catalog_item_consumer, :for_flow, group:, service_account:) }

    let_it_be(:child_item_consumer) do
      create(
        :ai_catalog_item_consumer,
        :for_flow,
        project: project_with_consumer,
        parent_item_consumer: parent_item_consumer,
        item: parent_item_consumer.item
      )
    end

    let_it_be(:unrelated_item_consumer) do
      create(:ai_catalog_item_consumer, :for_flow, project: project_without_consumer_for_flow)
    end

    let_it_be(:project_item_consumer_with_no_parent) do
      create(:ai_catalog_item_consumer, project: project_without_consumer_for_flow, parent_item_consumer: nil)
    end

    let(:project_id) { project_with_consumer.id }

    subject(:service_account_needed_for_project) do
      described_class.service_account_needed_for_project?(service_account, project_id)
    end

    context 'when a consumer exists for the project' do
      it { is_expected.to be(true) }
    end

    context 'when the project was transferred out of the parent consumer top-level group' do
      let_it_be(:other_group) { create(:group) }

      before do
        Project.id_in(project_with_consumer.id).update_all(namespace_id: other_group.id)
      end

      it { is_expected.to be(false) }
    end

    context 'when a consumer does not exist for the project' do
      let(:project_id) { project_without_consumer_for_flow.id }

      it { is_expected.to be(false) }
    end

    context 'when the service account is nil' do
      let(:service_account) { nil }

      it { is_expected.to be(false) }
    end

    context 'when the project_id is nil' do
      let_it_be(:project_id) { nil }

      it { is_expected.to be(false) }
    end

    context 'when there is no parent item consumer' do
      let_it_be(:service_account) { create(:service_account) }

      it { is_expected.to be(false) }
    end

    context 'when an inheritance consumer on the root group holds the service account' do
      let_it_be(:root_group) { create(:group) }
      let_it_be(:subgroup) { create(:group, parent: root_group) }
      let_it_be(:inherited_project) { create(:project, namespace: subgroup) }
      let_it_be(:other_root_project) { create(:project, :in_group) }

      let_it_be(:inheritance_consumer) { create(:ai_catalog_item_consumer, :inheritance, group: root_group) }

      let(:service_account) { inheritance_consumer.service_account }
      let(:project_id) { inherited_project.id }

      it { is_expected.to be(true) }

      context 'when the project is outside the root group' do
        let(:project_id) { other_root_project.id }

        it { is_expected.to be(false) }
      end

      context 'when the inheritance consumer holds a different service account' do
        let(:service_account) { create(:service_account, provisioned_by_group: root_group) }

        it { is_expected.to be(false) }
      end

      context 'when the service account is nil and the root group has an agent inheritance consumer' do
        let_it_be(:agent_inheritance_consumer) do
          create(:ai_catalog_item_consumer, :inheritance, group: root_group,
            item: create(:ai_catalog_agent, :public), service_account: nil)
        end

        let(:service_account) { nil }

        it { is_expected.to be(false) }
      end
    end
  end

  describe '#pinned_version' do
    let_it_be(:project) { create(:project) }
    let_it_be_with_reload(:item) { create(:ai_catalog_flow, project: project) }

    let(:item_consumer) { create(:ai_catalog_item_consumer, item: item, project: project) }

    context 'when pinned_version_prefix is nil' do
      it 'returns the latest version' do
        expect(item_consumer.pinned_version).to eq(item.latest_version)
      end
    end

    context 'when pinned_version_prefix is set' do
      let_it_be_with_reload(:version) { create(:ai_catalog_flow_version, item: item, version: '2.5.0') }

      before do
        item_consumer.update!(pinned_version_prefix: '2.5.0')
      end

      it 'returns the resolved version' do
        expect(item_consumer.pinned_version).to eq(version)
      end
    end

    it 'is memoized' do
      first_result, second_result = nil

      first_call = ActiveRecord::QueryRecorder.new(skip_cached: false) do
        first_result = item_consumer.pinned_version
      end

      second_call = ActiveRecord::QueryRecorder.new(skip_cached: false) do
        second_result = item_consumer.pinned_version
      end

      expect(first_call.count).to be > 0
      expect(second_call.count).to eq(0)
      expect(first_result).to eq(second_result)
    end
  end

  describe '#active_service_account' do
    subject(:active_service_account) { item_consumer.active_service_account }

    context 'for child consumer' do
      let_it_be(:item_consumer) { create(:ai_catalog_item_consumer, :child_item_consumer) }

      it { is_expected.to eq(item_consumer.parent_item_consumer.service_account) }
    end

    context 'for parent consumer' do
      let_it_be(:item_consumer) { create(:ai_catalog_item_consumer, :parent_item_consumer) }

      it { is_expected.to eq(item_consumer.service_account) }
    end

    context 'for consumer without service account or parent' do
      let_it_be(:item_consumer) do
        create(:ai_catalog_item_consumer, :for_agent, service_account: nil, parent_item_consumer: nil)
      end

      it { is_expected.to be_nil }
    end
  end

  describe '#active_service_account_id' do
    subject(:active_service_account_id) { item_consumer.active_service_account_id }

    context 'for child consumer' do
      let_it_be(:item_consumer) { create(:ai_catalog_item_consumer, :child_item_consumer) }

      it { is_expected.to eq(item_consumer.parent_item_consumer.service_account_id).and(be_an(Integer)) }
    end

    context 'for parent consumer' do
      let_it_be(:item_consumer) { create(:ai_catalog_item_consumer, :parent_item_consumer) }

      it { is_expected.to eq(item_consumer.service_account_id).and(be_an(Integer)) }
    end

    context 'for consumer without service account or parent' do
      let_it_be(:item_consumer) do
        create(:ai_catalog_item_consumer, :for_agent, service_account: nil, parent_item_consumer: nil)
      end

      it { is_expected.to be_nil }
    end

    it 'does not load the service account' do
      item_consumer = create(:ai_catalog_item_consumer, :child_item_consumer).reload
      item_consumer.parent_item_consumer

      expect { item_consumer.active_service_account_id }.not_to exceed_query_limit(0)
    end
  end

  describe '#active_service_account_access_level' do
    let_it_be(:group) { create(:group) }
    let_it_be(:project) { create(:project, group: group) }
    let_it_be(:service_account) { create(:service_account, provisioned_by_group: group) }

    let_it_be(:parent_item_consumer) do
      create(:ai_catalog_item_consumer, :parent_item_consumer, group: group, service_account: service_account)
    end

    let_it_be(:item_consumer) do
      create(:ai_catalog_item_consumer, :for_flow,
        project: project, item: parent_item_consumer.item, parent_item_consumer: parent_item_consumer)
    end

    subject(:access_level) { item_consumer.active_service_account_access_level(project) }

    context 'when the account is a project member' do
      before_all do
        project.add_developer(service_account)
      end

      it { is_expected.to eq(Gitlab::Access::DEVELOPER) }
    end

    context 'when the account is not a project member' do
      it { is_expected.to be_nil }
    end

    context 'when there is no active service account' do
      let_it_be(:item_consumer) do
        create(:ai_catalog_item_consumer, :for_agent, service_account: nil, parent_item_consumer: nil)
      end

      it { is_expected.to be_nil }
    end
  end

  describe '#container' do
    context 'when item_consumer belongs to a project' do
      let(:item_consumer) { build_stubbed(:ai_catalog_item_consumer, project: build_stubbed(:project)) }

      it 'returns the project' do
        expect(item_consumer.container).to eq(item_consumer.project)
      end
    end

    context 'when item_consumer belongs to a group' do
      let(:item_consumer) do
        build_stubbed(:ai_catalog_item_consumer, :for_agent, group: build_stubbed(:group), project: nil)
      end

      it 'returns the group' do
        expect(item_consumer.container).to eq(item_consumer.group)
      end
    end
  end

  describe '#root_ancestor' do
    let_it_be(:group) { create(:group) }

    context 'when item_consumer belongs to a project' do
      let_it_be(:project) { create(:project, group: group) }
      let_it_be(:item_consumer) { create(:ai_catalog_item_consumer, project: project) }

      it 'returns the root ancestor of the project' do
        expect(item_consumer.root_ancestor).to eq(group)
      end
    end

    context 'when item_consumer belongs to a group' do
      let_it_be(:subgroup) { create(:group, parent: group) }
      let_it_be(:item_consumer) { create(:ai_catalog_item_consumer, :for_agent, group: subgroup) }

      it 'returns the root ancestor of the group' do
        expect(item_consumer.root_ancestor).to eq(group)
      end
    end
  end

  describe '#inherited_by?' do
    let_it_be(:group) { create(:group) }
    let_it_be(:project) { create(:project, group: group) }
    let_it_be(:subgroup_project) { create(:project, group: create(:group, parent: group)) }
    let_it_be(:other_project) { create(:project, :in_group) }

    context 'when the item consumer is an inheritance record' do
      let_it_be(:item_consumer) { create(:ai_catalog_item_consumer, :inheritance, group: group) }

      it 'returns true for projects in the top-level group and its subgroups', :aggregate_failures do
        expect(item_consumer.inherited_by?(project)).to be(true)
        expect(item_consumer.inherited_by?(subgroup_project)).to be(true)
      end

      it 'returns false for a project in another top-level group' do
        expect(item_consumer.inherited_by?(other_project)).to be(false)
      end
    end

    context 'when the item consumer is a direct record on the top-level group' do
      let_it_be(:item_consumer) { create(:ai_catalog_item_consumer, :parent_item_consumer, group: group) }

      it 'returns false' do
        expect(item_consumer.inherited_by?(project)).to be(false)
      end
    end
  end

  describe '#authorization_subject' do
    let(:project) { build_stubbed(:project) }

    context 'when item_consumer is an inheritance record' do
      let(:item_consumer) { build_stubbed(:ai_catalog_item_consumer, :inheritance) }

      it 'returns the item consumer scoped to the project', :aggregate_failures do
        policy_subject = item_consumer.authorization_subject(project: project)

        expect(policy_subject).to be_a(Ai::Catalog::ItemConsumerAuthorizationSubject)
        expect(policy_subject).to have_attributes(item_consumer: item_consumer, project: project)
      end

      it 'returns itself when given a group' do
        expect(item_consumer.authorization_subject(project: build_stubbed(:group))).to eq(item_consumer)
      end

      it 'returns itself when given nil' do
        expect(item_consumer.authorization_subject(project: nil)).to eq(item_consumer)
      end
    end

    context 'when item_consumer is a direct record' do
      let(:item_consumer) { build_stubbed(:ai_catalog_item_consumer, :parent_item_consumer) }

      it 'returns itself' do
        expect(item_consumer.authorization_subject(project: project)).to eq(item_consumer)
      end
    end
  end

  describe '.for_service_account' do
    let_it_be(:group) { create(:group) }
    let_it_be(:service_account) { create(:service_account, provisioned_by_group: group) }
    let_it_be(:item_consumer) { create(:ai_catalog_item_consumer, :for_flow, group:, service_account:) }

    subject(:for_service_account) { described_class.for_service_account(service_account.id) }

    it 'returns the consumer with the given service account' do
      expect(for_service_account).to contain_exactly(item_consumer)
    end

    context 'when the service account is not in use' do
      let_it_be(:service_account) { create(:service_account, provisioned_by_group: group) }

      it { is_expected.to be_empty }
    end
  end

  describe '.inherited_with_service_account_for' do
    let_it_be(:group) { create(:group) }
    let_it_be(:other_group) { create(:group) }

    let_it_be(:inheritance_consumer) { create(:ai_catalog_item_consumer, :inheritance, group: group) }
    let_it_be(:other_group_inheritance_consumer) { create(:ai_catalog_item_consumer, :inheritance, group: other_group) }
    let_it_be(:direct_consumer) { create(:ai_catalog_item_consumer, :for_flow, group: group) }
    let_it_be(:agent_inheritance_consumer) do
      create(:ai_catalog_item_consumer, :inheritance, group: group,
        item: create(:ai_catalog_agent, :public), service_account: nil)
    end

    it 'returns inheritance consumers with a service account on the given group' do
      expect(described_class.inherited_with_service_account_for(group)).to contain_exactly(inheritance_consumer)
    end

    it 'returns them for several groups' do
      expect(described_class.inherited_with_service_account_for([group, other_group]))
        .to contain_exactly(inheritance_consumer, other_group_inheritance_consumer)
    end
  end

  describe '.for_groups_with_service_account' do
    let_it_be(:group) { create(:group) }
    let_it_be(:flow_consumer) { create(:ai_catalog_item_consumer, :for_flow, group: group) }
    let_it_be(:agent_consumer) { create(:ai_catalog_item_consumer, :for_agent, group: group) }

    it 'returns the group consumers holding a service account' do
      expect(described_class.for_groups_with_service_account(group)).to contain_exactly(flow_consumer)
    end
  end

  describe '.with_parent_on_groups' do
    let_it_be(:project) { create(:project, :in_group) }
    let_it_be(:other_project) { create(:project, :in_group) }
    let_it_be(:project_consumer) { create(:ai_catalog_item_consumer, :child_item_consumer, project: project) }
    let_it_be(:other_project_consumer) do
      create(:ai_catalog_item_consumer, :child_item_consumer, project: other_project)
    end

    it 'returns the consumers whose parent is on the given groups' do
      expect(described_class.with_parent_on_groups(project.root_ancestor)).to contain_exactly(project_consumer)
    end

    it 'does not apply the outer scope to the parent lookup' do
      expect(described_class.for_projects(project).with_parent_on_groups(project.root_ancestor))
        .to contain_exactly(project_consumer)
    end
  end

  describe '.with_any_child_item_consumers' do
    let_it_be(:project) { create(:project, :in_group) }
    let_it_be(:child_consumer) { create(:ai_catalog_item_consumer, :child_item_consumer, project: project) }
    let_it_be(:parent_with_child) { child_consumer.parent_item_consumer }
    let_it_be(:parent_without_child) { create(:ai_catalog_item_consumer, :parent_item_consumer) }

    it 'returns the consumers that have at least one child' do
      expect(described_class.with_any_child_item_consumers).to contain_exactly(parent_with_child)
    end

    it 'does not apply the outer scope to the child lookup' do
      expect(described_class.for_groups(parent_with_child.group).direct.with_any_child_item_consumers)
        .to contain_exactly(parent_with_child)
    end
  end

  describe '.excluding_foundational_flows' do
    let_it_be(:project) { create(:project, :in_group) }
    let_it_be(:custom_flow_consumer) { create(:ai_catalog_item_consumer, :for_flow, project: project) }
    let_it_be(:foundational_flow_consumer) do
      create(:ai_catalog_item_consumer, project: project,
        item: create(:ai_catalog_flow, :with_foundational_flow_reference))
    end

    it 'excludes consumers of foundational flows' do
      expect(described_class.for_projects(project).excluding_foundational_flows)
        .to contain_exactly(custom_flow_consumer)
    end
  end

  describe 'scopes' do
    describe '.by_enabled' do
      let_it_be(:project) { create(:project) }
      let_it_be(:enabled_consumer) { create(:ai_catalog_item_consumer, project: project, enabled: true) }
      let_it_be(:disabled_consumer) { create(:ai_catalog_item_consumer, project: project, enabled: false) }

      it 'returns only enabled consumers when true' do
        expect(described_class.by_enabled(true)).to contain_exactly(enabled_consumer)
      end

      it 'returns only disabled consumers when false' do
        expect(described_class.by_enabled(false)).to contain_exactly(disabled_consumer)
      end
    end

    describe '.for_projects' do
      it 'includes records that belong to the given projects' do
        included_projects = create_list(:project, 2)
        included_item_consumers = included_projects.map do |project|
          create(:ai_catalog_item_consumer, project: project)
        end

        create(:ai_catalog_item_consumer, project: create(:project))

        expect(described_class.for_projects(included_projects)).to match_array(
          included_item_consumers
        )
      end
    end

    describe '.for_groups' do
      it 'includes records that belong to the given groups' do
        included_groups = create_list(:group, 2)
        included_item_consumers = included_groups.map do |group|
          create(:ai_catalog_item_consumer, group: group)
        end

        create(:ai_catalog_item_consumer, group: create(:group))

        expect(described_class.for_groups(included_groups)).to match_array(
          included_item_consumers
        )
      end
    end

    describe '.for_container_item_pairs' do
      let_it_be(:group) { create(:group) }
      let_it_be(:project1) { create(:project) }
      let_it_be(:project2) { create(:project) }
      let_it_be(:item1) { create(:ai_catalog_item) }
      let_it_be(:item2) { create(:ai_catalog_item) }
      let_it_be(:group_item1_consumer) { create(:ai_catalog_item_consumer, group: group, item: item1) }
      let_it_be(:project1_item1_consumer) { create(:ai_catalog_item_consumer, project: project1, item: item1) }
      let_it_be(:project1_item2_consumer) { create(:ai_catalog_item_consumer, project: project1, item: item2) }
      let_it_be(:project2_item1_consumer) { create(:ai_catalog_item_consumer, project: project2, item: item1) }

      context 'for groups' do
        it 'returns consumers matching the group-item pairs' do
          expect(described_class.for_container_item_pairs(:group, [[group.id, item1.id]])).to contain_exactly(
            group_item1_consumer
          )
        end
      end

      context 'for projects' do
        it 'returns consumers matching the project-item pairs' do
          container_item_pairs = [
            [project1.id, item1.id],
            [project1.id, item2.id]
          ]

          expect(described_class.for_container_item_pairs(:project, container_item_pairs)).to contain_exactly(
            project1_item1_consumer,
            project1_item2_consumer
          )
        end
      end

      context 'with non-existent pairs' do
        it 'returns empty result' do
          expect(described_class.for_container_item_pairs(:group,
            [[non_existing_record_id, non_existing_record_id]])).to be_empty
        end
      end

      context 'with unknown container type' do
        it 'raises an error' do
          expect { described_class.for_container_item_pairs(:invalid, [[1, 1]]) }
            .to raise_error(ArgumentError)
        end
      end
    end

    describe '.not_for_projects' do
      it 'excludes records that belong to the given projects' do
        excluded_projects = create_list(:project, 2)
        excluded_projects.each { |project| create(:ai_catalog_item_consumer, project: project) }
        included_item_consumers = create_list(:ai_catalog_item_consumer, 2, project: create(:project))

        expect(described_class.not_for_projects(excluded_projects)).to match_array(
          included_item_consumers
        )
      end

      it 'includes group records with no project' do
        excluded_project = create(:project)
        group_consumer = create(:ai_catalog_item_consumer, group: create(:group))

        expect(described_class.not_for_projects(excluded_project)).to include(group_consumer)
      end
    end

    describe '.any_outside_group_hierarchy?' do
      let_it_be(:top_level_group) { create(:group) }
      let_it_be(:subgroup) { create(:group, parent: top_level_group) }
      let_it_be(:project_in_top_level_group) { create(:project, group: subgroup) }
      let_it_be(:item) { create(:ai_catalog_item, :public, project: project_in_top_level_group) }

      let_it_be(:outside_group) { create(:group) }
      let_it_be(:project_outside_top_level_group) { create(:project, group: outside_group) }

      context 'when consumers exist outside the top-level group' do
        before_all do
          create(:ai_catalog_item_consumer, item: item, project: project_in_top_level_group)
          create(:ai_catalog_item_consumer, item: item, group: subgroup)
          create(:ai_catalog_item_consumer, item: item, project: project_outside_top_level_group)
          create(:ai_catalog_item_consumer, item: item, group: outside_group)
        end

        it 'returns true' do
          expect(item.consumers.any_outside_group_hierarchy?(top_level_group)).to be(true)
        end
      end

      context 'when all consumers are within the top-level group' do
        before_all do
          create(:ai_catalog_item_consumer, item: item, project: project_in_top_level_group)
          create(:ai_catalog_item_consumer, item: item, group: subgroup)
        end

        it 'returns false' do
          expect(item.consumers.any_outside_group_hierarchy?(top_level_group)).to be(false)
        end
      end

      context 'when there are no consumers' do
        it 'returns false' do
          expect(item.consumers.any_outside_group_hierarchy?(top_level_group)).to be(false)
        end
      end
    end

    describe '.pluck_item_ids' do
      it 'returns the item ids of at most the given number of consumers' do
        project = create(:project)
        item_consumers = create_list(:ai_catalog_item_consumer, 2, project: project)

        expect(described_class.for_projects(project).pluck_item_ids(1).size).to eq(1)
        expect(described_class.for_projects(project).pluck_item_ids(2))
          .to match_array(item_consumers.map(&:ai_catalog_item_id))
      end
    end

    describe '.for_item' do
      it 'filters records by the given item id' do
        project = create(:project)
        item_consumers = create_list(:ai_catalog_item_consumer, 2, project: project)

        expect(described_class.for_item(item_consumers[0].ai_catalog_item_id)).to contain_exactly(item_consumers[0])
      end
    end

    describe '.with_item_type' do
      it 'only includes items with the matching type' do
        project = create(:project)
        flow = create(:ai_catalog_flow)
        agent = create(:ai_catalog_agent)
        flow_consumer = create(:ai_catalog_item_consumer, project: project, item: flow)
        agent_consumer = create(:ai_catalog_item_consumer, project: project, item: agent)

        expect(described_class.with_item_type(:flow)).to contain_exactly(flow_consumer)
        expect(described_class.with_item_type(:agent)).to contain_exactly(agent_consumer)
      end
    end

    describe '.excluding_custom_agents' do
      let_it_be(:scope_project) { create(:project) }
      let_it_be(:agent) { create(:ai_catalog_agent, project: scope_project) }
      let_it_be(:flow) { create(:ai_catalog_flow, project: scope_project) }
      let_it_be(:agent_consumer) { create(:ai_catalog_item_consumer, project: scope_project, item: agent) }
      let_it_be(:flow_consumer) { create(:ai_catalog_item_consumer, project: scope_project, item: flow) }

      subject(:scoped_results) { described_class.where(project: scope_project).excluding_custom_agents }

      context 'when there are no foundational chat agent ids' do
        before do
          allow(Ai::Catalog::Item).to receive(:foundational_chat_agent_ids).and_return([])
        end

        it 'excludes all agent consumers' do
          expect(scoped_results).to contain_exactly(flow_consumer)
        end
      end

      context 'when foundational chat agent ids are present' do
        before do
          allow(Ai::Catalog::Item).to receive(:foundational_chat_agent_ids).and_return([agent.id])
        end

        it 'keeps foundational agent consumers' do
          expect(scoped_results).to contain_exactly(agent_consumer, flow_consumer)
        end
      end
    end

    describe '.excluding_custom_flows' do
      let_it_be(:scope_project) { create(:project) }
      let_it_be(:custom_flow_consumer) { create(:ai_catalog_item_consumer, :for_flow, project: scope_project) }
      let_it_be(:foundational_flow_consumer) do
        create(:ai_catalog_item_consumer, project: scope_project,
          item: create(:ai_catalog_item, :with_foundational_flow_reference))
      end

      let_it_be(:agent_consumer) { create(:ai_catalog_item_consumer, :for_agent, project: scope_project) }

      subject(:scoped_results) { described_class.where(project: scope_project) }

      it 'includes all consumers without the scope' do
        expect(scoped_results).to contain_exactly(custom_flow_consumer, foundational_flow_consumer, agent_consumer)
      end

      it 'excludes custom flow consumers but keeps foundational flows and other types' do
        expect(scoped_results.excluding_custom_flows).to contain_exactly(foundational_flow_consumer, agent_consumer)
      end
    end

    describe '.excluding_external_agents' do
      let_it_be(:scope_project) { create(:project) }
      let_it_be(:tp_consumer) { create(:ai_catalog_item_consumer, :for_third_party_flow, project: scope_project) }
      let_it_be(:flow_consumer) { create(:ai_catalog_item_consumer, :for_flow, project: scope_project) }
      let_it_be(:agent_consumer) { create(:ai_catalog_item_consumer, :for_agent, project: scope_project) }

      subject(:scoped_results) { described_class.where(project: scope_project) }

      it 'includes all consumers without the scope' do
        expect(scoped_results).to contain_exactly(tp_consumer, flow_consumer, agent_consumer)
      end

      it 'excludes external agent consumers but keeps other types' do
        expect(scoped_results.excluding_external_agents).to contain_exactly(flow_consumer, agent_consumer)
      end
    end

    describe '.with_items' do
      it 'preloads the item association' do
        project = create(:project)
        create(:ai_catalog_item_consumer, project: project)

        consumers = described_class.with_items

        expect(consumers.first.association(:item)).to be_loaded
      end
    end

    describe '.with_items_and_latest_versions' do
      it 'preloads the item and its latest version', :aggregate_failures do
        project = create(:project)
        create(:ai_catalog_item_consumer, project: project)

        consumer = described_class.with_items_and_latest_versions.first

        expect(consumer.association(:item)).to be_loaded
        expect(consumer.item.association(:latest_version)).to be_loaded
      end
    end

    describe '.for_catalog_items' do
      it 'filters records by the given item ids' do
        project = create(:project)
        item1 = create(:ai_catalog_item)
        item2 = create(:ai_catalog_item)
        item3 = create(:ai_catalog_item)

        consumer1 = create(:ai_catalog_item_consumer, project: project, item: item1)
        consumer2 = create(:ai_catalog_item_consumer, project: project, item: item2)
        create(:ai_catalog_item_consumer, project: project, item: item3) # not included

        expect(described_class.for_catalog_items([item1.id, item2.id])).to contain_exactly(consumer1, consumer2)
      end

      it 'returns empty when given empty array' do
        create(:ai_catalog_item_consumer, project: create(:project))

        expect(described_class.for_catalog_items([])).to be_empty
      end
    end

    describe '.with_items_configurable_for_project' do
      let_it_be(:project) { create(:project) }
      let_it_be(:other_project) { create(:project) }

      let_it_be(:public_item) { create(:ai_catalog_item, :public, project: other_project) }
      let_it_be(:private_item_for_project) { create(:ai_catalog_item, project: project) }
      let_it_be(:private_item_for_other_project) { create(:ai_catalog_item, project: other_project) }

      let_it_be(:public_item_consumer) { create(:ai_catalog_item_consumer, item: public_item, project: other_project) }
      let_it_be(:private_item_consumer_for_project) do
        create(:ai_catalog_item_consumer, item: private_item_for_project, project: project)
      end

      let_it_be(:private_item_consumer_for_other_project) do
        create(:ai_catalog_item_consumer, item: private_item_for_other_project, project: other_project)
      end

      it 'returns consumers with public items and items belonging to the given project' do
        expect(described_class.with_items_configurable_for_project(project.id)).to contain_exactly(
          public_item_consumer, private_item_consumer_for_project
        )
      end
    end

    describe '.with_items_visible_to_user' do
      let_it_be(:user) { create(:user) }
      let_it_be(:member_project) { create(:project, guests: user) }
      let_it_be(:other_project) { create(:project) }

      let_it_be(:public_consumer) do
        create(:ai_catalog_item_consumer, project: other_project,
          item: create(:ai_catalog_item, :public, project: other_project))
      end

      let_it_be(:member_private_consumer) do
        create(:ai_catalog_item_consumer, project: member_project,
          item: create(:ai_catalog_item, project: member_project))
      end

      let_it_be(:member_restricted_consumer) do
        create(:ai_catalog_item_consumer, project: member_project,
          item: create(:ai_catalog_item, :restricted, project: member_project))
      end

      let_it_be(:other_private_consumer) do
        create(:ai_catalog_item_consumer, project: other_project,
          item: create(:ai_catalog_item, project: other_project))
      end

      it 'returns consumers of public items and of items in projects the user is a member of' do
        expect(described_class.with_items_visible_to_user(user))
          .to contain_exactly(public_consumer, member_private_consumer, member_restricted_consumer)
      end

      it 'returns only consumers of public items without a user' do
        expect(described_class.with_items_visible_to_user(nil)).to contain_exactly(public_consumer)
      end
    end

    describe '.with_restricted_items_in_root_namespace' do
      let_it_be(:top_level_group) { create(:group) }
      let_it_be(:subgroup_project) { create(:project, group: create(:group, parent: top_level_group)) }

      let_it_be(:restricted_consumer) do
        create(:ai_catalog_item_consumer, group: top_level_group,
          item: create(:ai_catalog_item, :restricted, project: subgroup_project))
      end

      let_it_be(:public_consumer) do
        create(:ai_catalog_item_consumer, group: top_level_group,
          item: create(:ai_catalog_item, :public, project: subgroup_project))
      end

      let_it_be(:restricted_consumer_outside) do
        project = create(:project, group: create(:group))
        create(:ai_catalog_item_consumer, project: project,
          item: create(:ai_catalog_item, :restricted, project: project))
      end

      it 'returns only consumers of restricted items whose project is under the root namespace' do
        expect(described_class.with_restricted_items_in_root_namespace(top_level_group))
          .to contain_exactly(restricted_consumer)
      end
    end

    describe '.with_priority_ordering' do
      let_it_be(:user) { create(:user) }
      let_it_be(:developer_project) { create(:project, developers: user) }
      let_it_be(:reporter_project) { create(:project, reporters: user) }

      # Create items in random priority order to ensure ordering is from logic, not creation order
      let_it_be(:public_item) { create(:ai_catalog_item, :public) }

      let_it_be(:foundational_flow) do
        create(:ai_catalog_item, :with_foundational_flow_reference, :public,
          verification_level: :gitlab_maintained)
      end

      let_it_be(:private_item_in_developer_project) do
        create(:ai_catalog_item, project: developer_project)
      end

      let_it_be(:private_item_in_reporter_project) do
        create(:ai_catalog_item, project: reporter_project)
      end

      let_it_be(:external_agent) do
        create(:ai_catalog_agent, :public, verification_level: :gitlab_maintained)
      end

      # Create consumers in random order
      let_it_be(:public_item_consumer) do
        create(:ai_catalog_item_consumer, item: public_item, project: developer_project)
      end

      let_it_be(:foundational_flow_consumer) do
        create(:ai_catalog_item_consumer, item: foundational_flow, project: developer_project)
      end

      let_it_be(:private_item_consumer) do
        create(:ai_catalog_item_consumer, item: private_item_in_developer_project, project: developer_project)
      end

      let_it_be(:reporter_item_consumer) do
        create(:ai_catalog_item_consumer, item: private_item_in_reporter_project, project: reporter_project)
      end

      let_it_be(:external_agent_consumer) do
        create(:ai_catalog_item_consumer, item: external_agent, project: developer_project)
      end

      it 'returns all consumers ordered by priority including private items, excluding consumers from other projects' do
        result = described_class.with_priority_ordering(user).to_a

        expect(result).to eq([
          external_agent_consumer,
          foundational_flow_consumer,
          reporter_item_consumer,
          private_item_consumer,
          public_item_consumer
        ])
      end

      context 'when user is nil' do
        it 'returns consumers ordered by id descending' do
          result = described_class.with_priority_ordering(nil).to_a

          expect(result).to eq([
            external_agent_consumer,
            reporter_item_consumer,
            private_item_consumer,
            foundational_flow_consumer,
            public_item_consumer
          ])
        end
      end
    end

    describe '.with_usage_ordering' do
      let_it_be(:project) { create(:project) }

      let_it_be(:low_usage_item) { create(:ai_catalog_item, last_30_day_usage_count: 5) }
      let_it_be(:high_usage_item) { create(:ai_catalog_item, last_30_day_usage_count: 100) }
      let_it_be(:mid_usage_item_a) { create(:ai_catalog_item, last_30_day_usage_count: 50) }
      let_it_be(:mid_usage_item_b) { create(:ai_catalog_item, last_30_day_usage_count: 50) }

      let_it_be(:low_usage_consumer) { create(:ai_catalog_item_consumer, item: low_usage_item, project: project) }
      let_it_be(:high_usage_consumer) { create(:ai_catalog_item_consumer, item: high_usage_item, project: project) }
      let_it_be(:mid_usage_consumer_a) { create(:ai_catalog_item_consumer, item: mid_usage_item_a, project: project) }
      let_it_be(:mid_usage_consumer_b) { create(:ai_catalog_item_consumer, item: mid_usage_item_b, project: project) }

      it 'orders consumers by usage count descending with id descending tiebreak' do
        result = described_class.with_usage_ordering(:desc).to_a

        expect(result).to eq([
          high_usage_consumer,
          mid_usage_consumer_b,
          mid_usage_consumer_a,
          low_usage_consumer
        ])
      end

      it 'orders consumers by usage count ascending with id ascending tiebreak' do
        result = described_class.with_usage_ordering(:asc).to_a

        expect(result).to eq([
          low_usage_consumer,
          mid_usage_consumer_a,
          mid_usage_consumer_b,
          high_usage_consumer
        ])
      end
    end

    describe '.find_by_project_and_flow_reference' do
      let_it_be(:project) { create(:project) }
      let_it_be(:sast_item) do
        create(:ai_catalog_item, :flow,
          foundational_flow_reference: 'sast_fp_detection/v1',
          visibility: :public)
      end

      let_it_be(:vuln_context_item) do
        create(:ai_catalog_item, :flow,
          foundational_flow_reference: 'business_context_security_guidelines/experimental', visibility: :public)
      end

      let_it_be(:sast_consumer) { create(:ai_catalog_item_consumer, project: project, item: sast_item) }
      let_it_be(:vuln_context_consumer) { create(:ai_catalog_item_consumer, project: project, item: vuln_context_item) }

      it 'returns the consumer matching the flow reference' do
        result = described_class.find_by_project_and_flow_reference(
          project, 'business_context_security_guidelines/experimental'
        )

        expect(result).to eq(vuln_context_consumer)
      end

      it 'returns nil when no consumer matches' do
        result = described_class.find_by_project_and_flow_reference(
          project, 'nonexistent/flow'
        )

        expect(result).to be_nil
      end
    end

    describe '.without_service_accounts_hidden_from_user_lists' do
      let_it_be(:group) { create(:group) }
      let_it_be(:subgroup) { create(:group, parent: group) }
      let_it_be(:project) { create(:project, group: subgroup) }
      let_it_be(:code_review_account) { create(:composite_identity_service_account_for_project, project: project) }
      let_it_be(:sast_fp_account) { create(:composite_identity_service_account_for_project, project: project) }
      let_it_be(:other_flow_account) { create(:composite_identity_service_account_for_project, project: project) }
      let_it_be(:code_review_item) do
        create(:ai_catalog_item, :flow, :public,
          foundational_flow_reference: ::Ai::Catalog::FoundationalFlow.code_review_v1.foundational_flow_reference)
      end

      let(:users) { User.id_in([code_review_account, sast_fp_account, other_flow_account]) }

      before_all do
        sast_fp_item = create(:ai_catalog_item, :flow, :public, foundational_flow_reference: 'sast_fp_detection/v1')
        other_item = create(:ai_catalog_item, :flow, :public, foundational_flow_reference: 'developer/v1')

        create(:ai_catalog_item_consumer, group: group, item: code_review_item, service_account: code_review_account)
        create(:ai_catalog_item_consumer, group: group, item: sast_fp_item, service_account: sast_fp_account)
        create(:ai_catalog_item_consumer, group: group, item: other_item, service_account: other_flow_account)
      end

      def visible_users(namespace)
        described_class.without_service_accounts_hidden_from_user_lists(users, namespace)
      end

      where(:namespace) { [ref(:project), ref(:subgroup), ref(:group)] }

      with_them do
        it 'removes the root group accounts of flows hidden from user lists' do
          expect(visible_users(namespace)).to contain_exactly(other_flow_account)
        end
      end

      it 'keeps every user for a root group without such flow service accounts' do
        expect(visible_users(create(:group))).to match_array(users)
      end

      context 'when hide_untriggerable_flow_service_accounts is disabled' do
        before do
          stub_feature_flags(hide_untriggerable_flow_service_accounts: false)
        end

        it 'returns the relation unchanged' do
          expect(visible_users(project)).to be(users)
        end
      end

      context 'when the group also has a Code Review flow record without a service account' do
        before do
          build(:ai_catalog_item_consumer, group: group, item: code_review_item, service_account: nil)
            .save!(validate: false)
        end

        it 'keeps NULL out of the subquery so other users are still returned' do
          expect(visible_users(group)).to contain_exactly(other_flow_account)
        end
      end

      it 'returns the relation unchanged for a project in a personal namespace' do
        personal_project = create(:project, namespace: create(:user, :with_namespace).namespace)

        expect(visible_users(personal_project)).to be(users)
      end
    end

    describe '.with_synthesized_foundational_agent_consumers' do
      let_it_be(:foundational_agent) { create(:ai_catalog_item) }
      let_it_be(:foundational_agent2) { create(:ai_catalog_item) }

      let(:foundational_agent_ids) { [foundational_agent.id, foundational_agent2.id] }

      let(:foundational_agents_items_const) do
        [
          {
            id: 2,
            reference: 'duo_planner',
            version: 'experimental',
            name: 'Planner',
            global_catalog_id: foundational_agent.id,
            description: 'desc'
          },
          {
            id: 3,
            reference: 'analytics_agent',
            version: 'experimental',
            name: 'Planner',
            global_catalog_id: foundational_agent2.id,
            description: 'desc'
          }
        ]
      end

      # Reload both: foundational_agents_default_enabled changes in some specs, and the scope
      # reaches the group through project.root_ancestor, so a stale project keeps a stale group.
      let_it_be_with_reload(:group) { create(:group) }
      let_it_be_with_reload(:project) { create(:project, group:) }

      let_it_be_with_reload(:item) do
        create(:ai_catalog_item, :public, organization_id: nil, project_id: project.id)
      end

      let_it_be(:project_consumer) { create(:ai_catalog_item_consumer, project:, item:) }
      let_it_be(:group_consumer) { create(:ai_catalog_item_consumer, group:, item:) }

      let(:attributes) { { project_id: project.id } }

      let(:container) { project }

      subject(:with_synthesized_foundational_agent_consumers) do
        described_class.with_synthesized_foundational_agent_consumers(container, attributes)
      end

      before do
        allow(Ai::FoundationalChatAgent).to receive(:all).and_return(
          foundational_agents_items_const.map { |item| Ai::FoundationalChatAgent.new(item) }
        )
      end

      it 'includes synthetic items for the foundational agent consumers, as well as real consumers' do
        expect(with_synthesized_foundational_agent_consumers.pluck(:ai_catalog_item_id)).to contain_exactly(
          *foundational_agent_ids,
          project_consumer.ai_catalog_item_id,
          group_consumer.ai_catalog_item_id
        )
      end

      it 'sets the right attributes for the foundational agents' do
        foundational_agent_consumer = with_synthesized_foundational_agent_consumers
          .find_by(ai_catalog_item_id: foundational_agent.id)

        foundational_agent2_consumer = with_synthesized_foundational_agent_consumers
          .find_by(ai_catalog_item_id: foundational_agent2.id)

        expect(foundational_agent_consumer).to have_attributes(enabled: true, id: -1, kind: 'direct')
        expect(foundational_agent2_consumer).to have_attributes(enabled: true, id: -2, kind: 'direct')
      end

      context 'when the definitions list the later-created item first' do
        let(:foundational_agents_items_const) { super().reverse }

        it 'numbers the synthetic consumers in definition order' do
          expect(with_synthesized_foundational_agent_consumers.find_by(ai_catalog_item_id: foundational_agent2.id))
            .to have_attributes(id: -1)
          expect(with_synthesized_foundational_agent_consumers.find_by(ai_catalog_item_id: foundational_agent.id))
            .to have_attributes(id: -2)
        end
      end

      it 'applies filters to both the real and synthetic consumers' do
        filtered_by_project_consumers = with_synthesized_foundational_agent_consumers.where(project_id: project.id)
          .pluck(:ai_catalog_item_id)
        filtered_by_group_consumers = with_synthesized_foundational_agent_consumers.where(group_id: group.id)
          .pluck(:ai_catalog_item_id)

        expect(filtered_by_project_consumers).to contain_exactly(
          *foundational_agent_ids, project_consumer.ai_catalog_item_id
        )
        expect(filtered_by_group_consumers).to contain_exactly(group_consumer.ai_catalog_item_id)
      end

      context 'when the container is nil' do
        let(:container) { nil }

        it 'does not return any foundational agents' do
          expect(with_synthesized_foundational_agent_consumers.pluck(:ai_catalog_item_id))
            .not_to include(*foundational_agent_ids)
        end
      end

      context 'when there are no matching foundational agents in the DB' do
        let(:foundational_agents_items_const) do
          [
            {
              id: 2,
              reference: 'duo_planner',
              version: 'experimental',
              name: 'Planner',
              global_catalog_id: non_existing_record_id,
              description: 'desc'
            }
          ]
        end

        it 'does not include synthetic items for the foundational agent consumers' do
          expect(with_synthesized_foundational_agent_consumers).to contain_exactly(project_consumer, group_consumer)
        end
      end

      context 'when there are some foundational agents in the DB but not all' do
        let(:foundational_agents_items_const) do
          [
            {
              id: 2,
              reference: 'duo_planner',
              version: 'experimental',
              name: 'Planner',
              global_catalog_id: foundational_agent.id,
              description: 'desc'
            },
            {
              id: 3,
              reference: 'analytics_agent',
              version: 'experimental',
              name: 'Planner',
              global_catalog_id: non_existing_record_id,
              description: 'desc'
            }
          ]
        end

        it 'includes only the correct records' do
          expect(with_synthesized_foundational_agent_consumers.pluck(:ai_catalog_item_id)).to contain_exactly(
            foundational_agent.id,
            project_consumer.ai_catalog_item_id,
            group_consumer.ai_catalog_item_id
          )
        end
      end

      context 'when the root namespace has disabled foundational agents' do
        before do
          group.ai_settings.update!(foundational_agents_default_enabled: false)
        end

        it 'returns no foundational agents' do
          expect(with_synthesized_foundational_agent_consumers.pluck(:ai_catalog_item_id))
            .not_to include(foundational_agent.id, foundational_agent2.id)
        end

        context 'when an agent has been explicitly enabled' do
          let_it_be(:namespace_foundational_agent_statuses) do
            create(:namespace_foundational_agent_statuses, namespace: group, reference: 'duo_planner')
          end

          it 'still returns no foundational agents while the group readiness card is on' do
            expect(with_synthesized_foundational_agent_consumers.pluck(:ai_catalog_item_id))
              .not_to include(foundational_agent.id, foundational_agent2.id)
          end

          context 'when the group readiness card is off' do
            before do
              stub_feature_flags(duo_group_agent_readiness_settings: false)
            end

            it 'only returns the enabled foundational agents' do
              expect(with_synthesized_foundational_agent_consumers.pluck(:ai_catalog_item_id))
                .to include(foundational_agent.id)
                .and not_include(foundational_agent2.id)
            end
          end
        end
      end

      context 'when the given attributes explicitly set an enum column (e.g. kind)' do
        let(:attributes) { { project_id: project.id, kind: :inheritance } }

        it 'builds valid SQL for the synthesized consumers' do
          expect { with_synthesized_foundational_agent_consumers.to_a }.not_to raise_error
        end

        it 'preserves the explicitly assigned enum value' do
          foundational_agent_consumer = with_synthesized_foundational_agent_consumers
            .find_by(ai_catalog_item_id: foundational_agent.id)

          expect(foundational_agent_consumer.kind).to eq('inheritance')
        end
      end
    end
  end

  describe '#blocked_by_settings_for?' do
    let_it_be_with_refind(:root_group) { create(:group) }
    let_it_be_with_refind(:project) { create(:project, group: create(:group, parent: root_group)) }
    let_it_be_with_refind(:outside_group) { create(:group) }
    let_it_be_with_refind(:outside_project) { create(:project, group: outside_group) }
    let_it_be(:flow) { create(:ai_catalog_flow, :public, project: create(:project, group: root_group)) }
    let_it_be(:third_party_flow) { create(:ai_catalog_third_party_flow, :public, project: outside_project) }

    let(:item) { flow }
    let(:container) { project }
    let(:item_consumer) { build_stubbed(:ai_catalog_item_consumer, :inheritance, group: root_group, item: item) }

    subject(:blocked) { item_consumer.blocked_by_settings_for?(container) }

    before do
      allow(::Gitlab::Llm::StageCheck).to receive(:available?).and_return(true)
      [root_group, outside_group].each do |group|
        group.namespace_settings.update!(duo_custom_flows_enabled: true, duo_external_agents_enabled: true)
      end
    end

    it { is_expected.to be(false) }

    context 'when custom flows are turned off' do
      before do
        root_group.namespace_settings.update!(duo_custom_flows_enabled: false)
      end

      it { is_expected.to be(true) }
    end

    context 'when the license does not include custom flows' do
      before do
        allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :ai_catalog_flows).and_return(false)
      end

      it { is_expected.to be(true) }
    end

    context 'with an external agent' do
      let(:item) { third_party_flow }

      it { is_expected.to be(false) }

      context 'when external agents are turned off' do
        before do
          root_group.namespace_settings.update!(duo_external_agents_enabled: false)
        end

        it { is_expected.to be(true) }
      end
    end

    context 'with a custom agent' do
      let(:item) { create(:ai_catalog_agent, :public, project: outside_project) }

      it { is_expected.to be(false) }

      context 'when custom agents are turned off' do
        before do
          root_group.namespace_settings.update!(duo_custom_agents_enabled: false)
        end

        it { is_expected.to be(true) }
      end
    end

    context 'with an ultimate-only foundational flow' do
      let(:item) { create(:ai_catalog_item, :risk_assessment_v1, project: outside_project) }

      before do
        allow(item).to receive(:foundational_flow)
          .and_return(instance_double(::Ai::Catalog::FoundationalFlow, blocked_by_settings_for?: false))
        stub_licensed_features(ai_features: ai_features)
      end

      context 'with the ai_features license' do
        let(:ai_features) { true }

        it { is_expected.to be(false) }
      end

      context 'without the ai_features license' do
        let(:ai_features) { false }

        it { is_expected.to be(true) }
      end
    end

    context 'when the foundational flow is blocked by its own settings' do
      let(:item) { create(:ai_catalog_item, :with_foundational_flow_reference, project: outside_project) }

      before do
        allow(item).to receive(:foundational_flow)
          .and_return(instance_double(::Ai::Catalog::FoundationalFlow, blocked_by_settings_for?: true))
      end

      it { is_expected.to be(true) }
    end

    context 'when the top-level group confines the AI Catalog to its hierarchy' do
      before do
        root_group.ai_settings.update!(ai_catalog_restricted_to_group_hierarchy: true)
      end

      it { is_expected.to be(false) }

      context 'with an item from outside the hierarchy' do
        let(:item) { third_party_flow }

        it { is_expected.to be(true) }
      end
    end

    context 'with a restricted item' do
      let(:item) { create(:ai_catalog_flow, :restricted, project: create(:project, group: root_group)) }

      it 'allows the item only under its own top-level group', :aggregate_failures do
        expect(item_consumer.blocked_by_settings_for?(project)).to be(false)
        expect(item_consumer.blocked_by_settings_for?(root_group)).to be(false)
        expect(item_consumer.blocked_by_settings_for?(outside_project)).to be(true)
      end
    end
  end

  describe '#third_party_flow_blocked_for?' do
    let_it_be_with_refind(:root_group) { create(:group) }
    let_it_be_with_refind(:project) { create(:project, group: create(:group, parent: root_group)) }

    let(:item_consumer) { build_stubbed(:ai_catalog_item_consumer, :inheritance, group: root_group, item: item) }

    subject(:blocked) { item_consumer.third_party_flow_blocked_for?(project) }

    before do
      stub_stage_checks(project, third_party_flows: available)
    end

    context 'with a third-party flow' do
      let(:item) { create(:ai_catalog_third_party_flow, :public, project: create(:project, group: root_group)) }

      context 'when the third-party flows stage check is available' do
        let(:available) { true }

        it { is_expected.to be(false) }
      end

      context 'when the third-party flows stage check is not available' do
        let(:available) { false }

        it { is_expected.to be(true) }
      end
    end

    context 'with a non-third-party flow' do
      let(:item) { create(:ai_catalog_flow, :public, project: create(:project, group: root_group)) }
      let(:available) { false }

      it { is_expected.to be(false) }
    end
  end
end
