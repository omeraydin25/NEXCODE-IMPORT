# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Analytics::KnowledgeGraph::OrbitLicense, feature_category: :knowledge_graph do
  let_it_be(:user) { create(:user) }

  describe '.available_for?' do
    subject(:available) { described_class.available_for?(user) }

    context 'when user is nil' do
      let(:user) { nil }

      it { is_expected.to be(false) }
    end

    context 'on self-managed' do
      before do
        stub_saas_features(gitlab_com_subscriptions: false)
      end

      context 'when the instance license includes :orbit and the instance holds the orbit_promo add-on' do
        before do
          stub_licensed_features(orbit: true)
          create(:gitlab_subscription_add_on_purchase, :orbit_promo, :self_managed)
        end

        it { is_expected.to be(true) }
      end

      context 'when the instance license does not include :orbit' do
        before do
          stub_licensed_features(orbit: false)
        end

        it { is_expected.to be(false) }
      end
    end

    context 'on SaaS with the Orbit promo access gate', :saas_gitlab_com_subscriptions do
      let_it_be(:group) { create(:group).tap { |g| g.add_reporter(user) } }

      before do
        stub_licensed_features(orbit: true)
      end

      it { is_expected.to be(false) }

      context 'when the root group has an active orbit_promo add-on' do
        before_all do
          create(:gitlab_subscription_add_on_purchase, :orbit_promo, namespace: group)
        end

        it { is_expected.to be(true) }
      end

      context 'when another root group has a trial in progress' do
        before_all do
          trial_group = create(:group).tap { |g| g.add_reporter(user) }
          create(:orbit_namespace_enrollment, namespace: trial_group)
          create(:knowledge_graph_enabled_namespace, namespace: trial_group)
        end

        it { is_expected.to be(true) }
      end

      it 'does not run more queries for more root groups' do
        control = ActiveRecord::QueryRecorder.new { described_class.available_for?(user) }

        create_list(:group, 2).each { |root| root.add_reporter(user) }

        expect { described_class.available_for?(user) }.not_to exceed_query_limit(control)
      end
    end

    context 'on SaaS', :saas_gitlab_com_subscriptions do
      context 'when the user has no authorized groups' do
        it { is_expected.to be(false) }
      end

      context 'when the user belongs to a top-level group with the orbit_promo add-on' do
        let_it_be(:group) { create(:group).tap { |g| g.add_reporter(user) } }

        before do
          create(:gitlab_subscription_add_on_purchase, :orbit_promo, namespace: group)
        end

        it { is_expected.to be(true) }
      end

      context 'when the user belongs to a top-level group without the orbit_promo add-on' do
        let_it_be(:group) { create(:group).tap { |g| g.add_reporter(user) } }

        it { is_expected.to be(false) }
      end

      context 'when the user is a Reporter only on a subgroup' do
        # authorized_groups.top_level is empty for this user (authorized_groups
        # excludes ancestors of direct memberships), so the old predicate
        # denied them. Resolution via traversal_ids.first must now recognize
        # the licensed + enrolled root.
        let_it_be(:root_group) { create(:group) }
        let_it_be(:subgroup) { create(:group, parent: root_group) }

        let!(:orbit_promo_add_on) { create(:gitlab_subscription_add_on_purchase, :orbit_promo, namespace: root_group) }

        before_all do
          subgroup.add_reporter(user)
        end

        it 'has an empty authorized_groups.top_level, confirming the old check would deny' do
          expect(user.authorized_groups.top_level).to be_empty
        end

        it { is_expected.to be(true) }

        context 'when the root namespace has no orbit_promo add-on' do
          let!(:orbit_promo_add_on) { nil }

          it { is_expected.to be(false) }
        end
      end

      context 'with sibling subgroups under one root' do
        # Reporter on subgroup A only; sibling B is untouched. Entitlement is a
        # per-user boolean resolved from the user's own paths, so membership in
        # A grants entitlement through the shared root without depending on B.
        let_it_be(:root_group) { create(:group) }
        let_it_be(:subgroup_a) { create(:group, parent: root_group) }
        let_it_be(:subgroup_b) { create(:group, parent: root_group) }

        before_all do
          subgroup_a.add_reporter(user)
        end

        before do
          create(:gitlab_subscription_add_on_purchase, :orbit_promo, namespace: root_group)
        end

        it { is_expected.to be(true) }
      end

      context 'when the user is a Reporter on a subgroup of a root without the orbit_promo add-on' do
        let_it_be(:root_group) { create(:group) }
        let_it_be(:subgroup) { create(:group, parent: root_group) }

        before_all do
          subgroup.add_reporter(user)
        end

        it { is_expected.to be(false) }
      end

      context 'when the user is a Guest on a subgroup of a root with the orbit_promo add-on' do
        # Below Reporter, so Search::GroupsFinder(min_access_level: REPORTER)
        # returns no rows and no root is resolved.
        let_it_be(:root_group) { create(:group) }
        let_it_be(:subgroup) { create(:group, parent: root_group) }

        before_all do
          subgroup.add_guest(user)
        end

        before do
          create(:gitlab_subscription_add_on_purchase, :orbit_promo, namespace: root_group)
        end

        it { is_expected.to be(false) }
      end

      context 'when the user has Reporter+ on two roots and only one has the orbit_promo add-on' do
        let_it_be(:add_on_root) { create(:group) }
        let_it_be(:other_root) { create(:group) }

        before_all do
          add_on_root.add_reporter(user)
          other_root.add_reporter(user)
        end

        before do
          create(:gitlab_subscription_add_on_purchase, :orbit_promo, namespace: add_on_root)
        end

        it { is_expected.to be(true) }
      end

      context 'when the user is Reporter+ on a group linked into a root with the orbit_promo add-on' do
        # Arm 3 (GroupGroupLink): the user is a direct member of `sharing_group`,
        # which is shared into `shared_root` at Reporter. Search::GroupsFinder
        # resolves this path to `shared_root`'s traversal, so the user is
        # entitled through a root they have no direct membership in. This is the
        # shared/invited-group behavior called out as a live (admitted) case in
        # open question 1 of the tracking issue.
        let_it_be(:shared_root) { create(:group) }
        let_it_be(:sharing_group) { create(:group) }

        before_all do
          create(:group_group_link, shared_group: shared_root, shared_with_group: sharing_group,
            group_access: Gitlab::Access::REPORTER)
          sharing_group.add_reporter(user)
        end

        before do
          create(:gitlab_subscription_add_on_purchase, :orbit_promo, namespace: shared_root)
        end

        it { is_expected.to be(true) }
      end

      context 'when the user is Reporter+ only through a project (no group membership)' do
        # Deliberate behavior change from the old top-level check, pending a
        # Product decision (tracked with the billing/SOX open questions on the
        # issue). The old predicate iterated `user.authorized_groups.top_level`,
        # which unions `authorized_projects` root ancestors, so a project-only
        # Reporter+ member under a licensed root WAS entitled. Path-based
        # resolution uses Search::GroupsFinder, which has no project-authorization
        # arm, so this user is now denied. This spec pins the current behavior so
        # neither direction regresses silently and the decision stays visible.
        let_it_be(:root_group) { create(:group) }
        let_it_be(:subgroup) { create(:group, parent: root_group) }
        let_it_be(:project) { create(:project, group: subgroup) }

        before_all do
          project.add_reporter(user)
        end

        before do
          create(:gitlab_subscription_add_on_purchase, :orbit_promo, namespace: root_group)
        end

        it 'has the project root in authorized_groups.top_level (old check would allow)' do
          expect(user.authorized_groups.top_level).to include(root_group)
        end

        it { is_expected.to be(false) }
      end

      context 'with caching', :use_clean_rails_memory_store_caching do
        let_it_be(:group) { create(:group).tap { |g| g.add_reporter(user) } }
        let(:cache_key) { ['users', user.id, described_class::CACHE_KEY] }

        context 'when the result is positive' do
          before do
            create(:gitlab_subscription_add_on_purchase, :orbit_promo, namespace: group)
          end

          it 'runs the expensive root resolution only once per user within the cache window' do
            # Spy on the actual expensive work (the Search::GroupsFinder query that
            # backs MemberGroups#root_ids), not the wrapper method, so
            # the assertion proves resolution is genuinely skipped on the cache hit.
            expect(::Search::GroupsFinder).to receive(:new).once.and_call_original

            2.times { described_class.available_for?(user) }
          end

          it 'caches the result with the positive TTL' do
            allow(Rails.cache).to receive(:write).and_call_original

            described_class.available_for?(user)

            expect(Rails.cache).to have_received(:write).with(
              cache_key, true, expires_in: described_class::POSITIVE_CACHE_PERIOD
            )
          end
        end

        context 'when the result is negative' do
          it 'does not rerun root resolution for a cached denied result', :aggregate_failures do
            expect(::Search::GroupsFinder).to receive(:new).once.and_call_original

            2.times { expect(described_class.available_for?(user)).to be(false) }
          end

          it 'caches the result with the negative TTL' do
            allow(Rails.cache).to receive(:write).and_call_original

            described_class.available_for?(user)

            expect(Rails.cache).to have_received(:write).with(
              cache_key, false, expires_in: described_class::NEGATIVE_CACHE_PERIOD
            )
          end
        end
      end
    end
  end

  describe '.status_available_for?' do
    before do
      stub_saas_features(gitlab_com_subscriptions: false)
      stub_licensed_features(orbit: true)
    end

    it 'is true on an instance with a license, but no trial or purchase' do
      expect(described_class.status_available_for?(user)).to be(true)
      expect(described_class.available_for?(user)).to be(false)
    end

    it 'is false on an instance without the :orbit license' do
      stub_licensed_features(orbit: false)

      expect(described_class.status_available_for?(user)).to be(false)
    end

    it 'is false without a user' do
      expect(described_class.status_available_for?(nil)).to be(false)
    end

    it 'follows available_for? on GitLab.com', :saas do
      stub_saas_features(gitlab_com_subscriptions: true)
      expect(described_class).to receive(:available_for?).with(user).and_return(false)

      expect(described_class.status_available_for?(user)).to be(false)
    end
  end

  describe '.entitled?', :saas_gitlab_com_subscriptions do
    let_it_be(:root_group) { create(:group) }
    let_it_be(:project) { create(:project, group: create(:group, parent: root_group)) }

    subject(:entitled) { described_class.entitled?(project) }

    before do
      stub_licensed_features(orbit: true)
    end

    it 'denies a licensed group without the add-on or a trial' do
      expect(entitled).to be(false)
    end

    context 'with an active orbit_promo add-on' do
      before_all do
        create(:gitlab_subscription_add_on_purchase, :orbit_promo, namespace: root_group)
      end

      it { is_expected.to be(true) }
    end

    context 'with an expired orbit_promo add-on' do
      before_all do
        create(:gitlab_subscription_add_on_purchase, :orbit_promo, :expired, namespace: root_group)
      end

      it { is_expected.to be(false) }
    end

    context 'with a trial in progress' do
      before_all do
        create(:orbit_namespace_enrollment, namespace: root_group)
      end

      it 'is entitled when Orbit is on for the group' do
        create(:knowledge_graph_enabled_namespace, namespace: root_group)

        expect(entitled).to be(true)
      end

      it 'is not entitled when Orbit is off, because the ended-trials cron does not check the group' do
        expect(entitled).to be(false)
      end
    end

    context 'with an ended trial' do
      before_all do
        create(:orbit_namespace_enrollment, namespace: root_group, trial_ended_at: 1.day.ago)
        create(:knowledge_graph_enabled_namespace, namespace: root_group)
      end

      it { is_expected.to be(false) }
    end

    context 'with a beta enrollment' do
      before_all do
        create(:orbit_namespace_enrollment, :beta, namespace: root_group)
        create(:knowledge_graph_enabled_namespace, namespace: root_group)
      end

      it { is_expected.to be(false) }
    end

    context 'on self-managed with the orbit_promo add-on' do
      before do
        stub_saas_features(gitlab_com_subscriptions: false)
        create(:gitlab_subscription_add_on_purchase, :orbit_promo, :self_managed)
      end

      it { is_expected.to be(true) }
    end
  end
end
