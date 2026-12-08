# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Orbit GitLab.com access override', feature_category: :knowledge_graph do
  let_it_be_with_reload(:group) { create(:group) }
  let_it_be(:subgroup) { create(:group, parent: group) }
  let_it_be(:project) { create(:project, group: subgroup) }
  let_it_be(:other_group) { create(:group) }
  let_it_be(:owner) { create(:user, owner_of: [group, other_group]) }
  let_it_be(:member) { create(:user, developer_of: group) }
  let_it_be(:outsider) { create(:user) }

  let(:account) { ::Analytics::Orbit::Billing.account_for(group) }

  def entitled?(resource)
    ::Analytics::KnowledgeGraph::OrbitLicense.entitled?(resource)
  end

  context 'on GitLab.com', :saas_gitlab_com_subscriptions, :use_clean_rails_memory_store_caching do
    context 'without the flag' do
      it 'gives a group without the add-on or a trial no access' do
        expect(entitled?(group)).to be(false)
        expect(account.eligible?).to be(false)
        expect(::Analytics::Orbit::Billing.reject_gated_root_ids_without_access([group.id])).to be_empty
        expect(Ability.allowed?(owner, :update_knowledge_graph_setting, group)).to be(false)
        expect(::Analytics::KnowledgeGraph::OrbitLicense.available_for?(member)).to be(false)
      end
    end

    context 'with the flag on for a subgroup' do
      before do
        stub_feature_flags(orbit_gitlab_com_access_override: subgroup)
      end

      it 'has no effect' do
        expect(entitled?(group)).to be(false)
        expect(entitled?(subgroup)).to be(false)
      end
    end

    context 'with the flag on for the group' do
      before do
        stub_feature_flags(orbit_gitlab_com_access_override: group)
      end

      it 'grants what the orbit_promo add-on grants, without a trial' do
        expect(entitled?(group)).to be(true)
        expect(account.eligible?).to be(true)
        expect(account.setting_changeable?(group)).to be(true)
        expect(account.trial_offered?).to be(false)
        expect(account.turn_on).to be_allowed
      end

      it 'entitles projects in subgroups, and not other groups' do
        expect(entitled?(project)).to be(true)
        expect(entitled?(other_group)).to be(false)
      end

      it 'lets the Owner change the setting and offers no trial' do
        expect(Ability.allowed?(owner, :update_knowledge_graph_setting, group)).to be(true)
        expect(Ability.allowed?(owner, :start_orbit_trial, group)).to be(false)
        expect(Ability.allowed?(owner, :read_orbit_trial, group)).to be(false)
      end

      it 'gives members user-level access and outsiders none' do
        expect(::Analytics::KnowledgeGraph::OrbitLicense.available_for?(member)).to be(true)
        expect(::Analytics::KnowledgeGraph::OrbitLicense.available_for?(outsider)).to be(false)
      end

      it 'agrees with the batch forms' do
        expect(::Analytics::Orbit::Billing.reject_gated_root_ids_without_access([group.id, other_group.id]))
          .to contain_exactly(group.id)
        expect(::Analytics::Orbit::Billing.any_entitled_root?([group.id])).to be(true)
        expect(::Analytics::Orbit::Billing.any_entitled_root?([other_group.id])).to be(false)
      end

      it 'lets an Owner turn Orbit on as a direct enrollment without calling CustomersDot' do
        expect(::Analytics::Orbit::Trial).not_to receive(:status_for)
        expect(::Analytics::Orbit::Trial).not_to receive(:request_status_for)

        result = ::Analytics::KnowledgeGraph::ToggleNamespaceService
          .new(group: group, current_user: owner, enabled: true).execute

        expect(result).to be_success
        expect(group.reload.orbit_namespace_enrollment).to be_direct
      end

      it 'makes the group an Orbit billing namespace candidate for members once Orbit is on' do
        create(:knowledge_graph_enabled_namespace, namespace: group)

        finder = ::Analytics::KnowledgeGraph::GoverningNamespaceFinder.new(member)

        expect(finder.candidates).to contain_exactly(group)
        expect(finder.single_candidate_fallback).to eq(group)
      end

      it 'keeps Orbit on when the ended-trials cron runs' do
        create(:orbit_namespace_enrollment, source: :direct, namespace: group)
        create(:knowledge_graph_enabled_namespace, namespace: group)

        ::Analytics::Orbit::DisableEndedTrialsWorker.new.perform(group.id, group.id)

        expect(group.reload.knowledge_graph_enabled_namespace).to be_present
      end
    end

    context 'when the flag is removed from a group that has Orbit on' do
      before do
        create(:orbit_namespace_enrollment, source: :direct, namespace: group)
        create(:knowledge_graph_enabled_namespace, namespace: group)
      end

      it 'turns Orbit off on the next ended-trials cron run' do
        ::Analytics::Orbit::DisableEndedTrialsWorker.new.perform(group.id, group.id)

        expect(group.reload.knowledge_graph_enabled_namespace).to be_nil
      end
    end
  end

  context 'on GitLab Self-Managed' do
    before do
      stub_feature_flags(orbit_gitlab_com_access_override: true)
    end

    it 'never applies' do
      expect(::Analytics::Orbit::Billing::GroupAccount.access_override_for?(group)).to be(false)
      expect(::Analytics::Orbit::Billing.account_for(group)).to be_a(::Analytics::Orbit::Billing::InstanceAccount)
    end
  end
end
