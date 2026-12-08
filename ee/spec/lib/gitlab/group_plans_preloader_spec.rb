# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::GroupPlansPreloader, :saas, :request_store do
  describe '#preload' do
    let_it_be(:premium_plan) { ::GitlabSubscriptions::SystemDefined::Plan.find_by(name: 'premium') }
    let_it_be(:ultimate_plan) { ::GitlabSubscriptions::SystemDefined::Plan.find_by(name: 'ultimate') }

    let(:preloaded_groups) { described_class.new.preload(pristine_groups) }

    context 'when a subscription has hosted_plan_name_uid but no hosted_plan_id' do
      let_it_be(:uid_only_group) do
        group = create(:group, name: 'uid-only')
        # A uid-only subscription is the permanent state once hosted_plan_id is
        # dropped (https://gitlab.com/gitlab-org/gitlab/-/work_items/600315), so
        # plans must resolve from hosted_plan_name_uid alone.
        create(:gitlab_subscription, namespace: group, hosted_plan: nil,
          hosted_plan_name_uid: Plan::PLAN_NAME_UID_LIST[:ultimate])
        group
      end

      let(:pristine_groups) { Group.where(id: uid_only_group.id) }

      it 'resolves the plan via the uid, not the id' do
        expect(preloaded_groups.first.actual_plan).to eq(ultimate_plan)
      end
    end

    before_all do
      group1 = create(:group, name: 'group-1')
      create(:gitlab_subscription, namespace: group1, hosted_plan: premium_plan)

      group2 = create(:group, name: 'group-2')
      create(:gitlab_subscription, namespace: group2, hosted_plan: ultimate_plan)

      create(:group, name: 'group-3', parent: group1)
    end

    shared_examples 'preloading cases' do
      it 'only executes three SQL queries to preload the data' do
        amount = ActiveRecord::QueryRecorder
          .new { preloaded_groups }
          .count

        # One query to _just_ get the groups, one to get their Organizations for the organization_billing check,
        # and one to get the groups and their ancestors.
        expect(amount).to eq(3)
      end

      it 'associates the correct plans with the correct groups' do
        expect(preloaded_groups[0].actual_plan).to eq(premium_plan)
        expect(preloaded_groups[1].actual_plan).to eq(ultimate_plan)
        expect(preloaded_groups[2].actual_plan).to eq(premium_plan)
      end

      it 'does not execute any queries for preloaded plans' do
        preloaded_groups

        amount = ActiveRecord::QueryRecorder
          .new { preloaded_groups.each(&:actual_plan) }
          .count

        expect(amount).to be_zero
      end
    end

    context 'when an ActiveRecord relationship is provided' do
      let(:pristine_groups) { Group.order(id: :asc) }

      it_behaves_like 'preloading cases'
    end

    context 'when an array of groups is provided' do
      let(:pristine_groups) { Group.order(id: :asc).to_a }

      it_behaves_like 'preloading cases'
    end

    context 'when the groups are in the default Organization' do
      # rubocop:disable Gitlab/RSpec/AvoidCreateDefaultOrganization -- exercising the default Organization short-circuit
      let_it_be(:default_organization) { create(:organization, :default) }
      # rubocop:enable Gitlab/RSpec/AvoidCreateDefaultOrganization
      let_it_be(:default_organization_group) { create(:group, organization: default_organization) }

      let(:pristine_groups) { Group.id_in(default_organization_group) }

      before_all do
        create(:gitlab_subscription, namespace: default_organization_group, hosted_plan: premium_plan)
      end

      it 'skips the Organization lookup' do
        amount = ActiveRecord::QueryRecorder.new { preloaded_groups }.count

        expect(amount).to eq(2)
        expect(preloaded_groups.first.actual_plan).to eq(premium_plan)
      end
    end

    context 'when the groups are in a billed Organization' do
      let_it_be(:billed_organization) { create(:organization) }
      let_it_be(:nominated_group) { create(:group, organization: billed_organization) }
      let_it_be(:billed_group) { create(:group, organization: billed_organization) }
      let_it_be(:billed_subgroup) { create(:group, parent: billed_group) }

      let(:pristine_groups) { Group.id_in([billed_group, billed_subgroup]).order(id: :asc) }

      before_all do
        organization_subscription = create(:gitlab_subscription, namespace: nominated_group, hosted_plan: ultimate_plan)
        create(:gitlab_subscription, namespace: billed_group, hosted_plan: premium_plan)
        create(:organization_gitlab_subscription, organization: billed_organization,
          gitlab_subscription: organization_subscription)
      end

      context 'when organization_billing is enabled for the Organization' do
        before do
          stub_feature_flags(organization_billing: billed_organization)
        end

        it "assigns the Organization's plan to the group and its subgroup" do
          expect(preloaded_groups.map(&:actual_plan)).to eq([ultimate_plan, ultimate_plan])
        end
      end

      context 'when organization_billing is disabled' do
        before do
          stub_feature_flags(organization_billing: false)
        end

        it 'assigns the own plan to the group and its subgroup' do
          expect(preloaded_groups.map(&:actual_plan)).to eq([premium_plan, premium_plan])
        end
      end
    end

    context 'when Group relation is empty' do
      let(:pristine_groups) { Group.none }

      it 'does not make any requests' do
        amount = ActiveRecord::QueryRecorder.new { preloaded_groups }.count

        expect(amount).to be_zero
      end
    end

    context 'when gitlab_com_subscriptions are not availale' do
      let(:pristine_groups) { Group.order(id: :asc) }

      before do
        stub_saas_features(gitlab_com_subscriptions: false)
      end

      it 'does not preload the plans' do
        preloaded_groups.each do |group|
          expect(Gitlab::SafeRequestStore.read(group.actual_plan_store_key)).to be_nil
        end
      end
    end
  end
end
