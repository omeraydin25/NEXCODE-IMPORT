# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSubscriptions::CachedPlanTier, :saas_gitlab_com_subscriptions, :request_store,
  :use_clean_rails_memory_store_caching, feature_category: :rate_limiting do
  let_it_be(:user) { create(:user) }
  let_it_be(:group) { create(:group) }

  def uid_for(plan_name)
    ::GitlabSubscriptions::SystemDefined::Plan.uids_for_names([plan_name]).first
  end

  def clear_caches
    Rails.cache.clear
    ::Gitlab::SafeRequestStore.clear!
  end

  # Leaves out the Organizations lookup, which runs once organization_billing may be on.
  def plan_query_count(&block)
    ActiveRecord::QueryRecorder.new(&block).log.grep_v(/FROM "organizations"/).size
  end

  describe '.for_root_namespace_id' do
    let_it_be_with_reload(:subscription) { create(:gitlab_subscription, :free, namespace: group) }

    def tier_for(plan_name)
      subscription.update_column(:hosted_plan_name_uid, uid_for(plan_name))
      clear_caches

      described_class.for_root_namespace_id(group.id)
    end

    # SystemDefined::Plan.tier_for owns the name mapping; this proves the uid reaches it.
    it 'reads the tier of the plan the subscription names', :aggregate_failures do
      expect(tier_for('premium')).to eq('premium')
      expect(tier_for('ultimate')).to eq('ultimate')
    end

    it 'returns free for a namespace with no subscription row' do
      expect(described_class.for_root_namespace_id(create(:group).id)).to eq('free')
    end

    it 'returns free for a namespace whose subscription carries no plan name uid' do
      expect(described_class.for_root_namespace_id(group.id)).to eq('free')
    end

    it 'returns free for a namespace that does not exist' do
      expect(described_class.for_root_namespace_id(non_existing_record_id)).to eq('free')
    end

    # An unsaved namespace has empty traversal_ids, so the caller folds to nil. Without
    # the guard every one of them would share the idless key.
    it 'returns free for a nil id without caching' do
      expect(Rails.cache).not_to receive(:fetch)

      expect(described_class.for_root_namespace_id(nil)).to eq('free')
    end

    # The argument has to be a root id; a caller that forgets to fold gets free
    # rather than the root's tier, which is silent, so pin it.
    it 'returns free for a subgroup id, since subscriptions only exist on roots' do
      subscription.update_column(:hosted_plan_name_uid, uid_for('ultimate'))
      subgroup = create(:group, parent: group)
      clear_caches

      expect(described_class.for_root_namespace_id(subgroup.id)).to eq('free')
    end

    it 'caches for ten minutes under a key named for the namespace, guarding the expiry stampede' do
      expect(Rails.cache).to receive(:fetch).with(
        "plan_tier:namespace:#{group.id}", expires_in: 10.minutes, race_condition_ttl: 10.seconds
      ).and_call_original

      described_class.for_root_namespace_id(group.id)
    end

    it 'reads the plan, then serves the request store' do
      subscription.update_column(:hosted_plan_name_uid, uid_for('premium'))
      clear_caches

      expect { described_class.for_root_namespace_id(group.id) }.to match_query_count(2)
      expect { described_class.for_root_namespace_id(group.id) }.to match_query_count(0)
    end

    it 'runs only the subscription query from before Organization billing while the flag is off for everyone',
      :aggregate_failures do
      allow(::GitlabSubscriptions::OrganizationBilling::OrganizationIds).to receive(:possibly_enabled?)
        .and_return(false)
      subscription.update_column(:hosted_plan_name_uid, uid_for('premium'))
      clear_caches

      recorder = ActiveRecord::QueryRecorder.new do
        expect(described_class.for_root_namespace_id(group.id)).to eq('premium')
      end

      expect(recorder.log).to contain_exactly(
        /\ASELECT "gitlab_subscriptions"\."hosted_plan_name_uid" FROM "gitlab_subscriptions"/
      )
      expect(recorder.log.grep(/JOIN|organizations/)).to be_empty
    end

    # Without this, the example above would pass on the request store alone and
    # prove nothing about the ten-minute Rails.cache entry.
    it 'serves a later request from Rails.cache, not just the request store', :aggregate_failures do
      subscription.update_column(:hosted_plan_name_uid, uid_for('premium'))
      clear_caches
      described_class.for_root_namespace_id(group.id)

      ::Gitlab::SafeRequestStore.clear!

      expect { described_class.for_root_namespace_id(group.id) }.to match_query_count(0)
      expect(described_class.for_root_namespace_id(group.id)).to eq('premium')
    end

    it 'loads no namespace record' do
      recorder = ActiveRecord::QueryRecorder.new { described_class.for_root_namespace_id(group.id) }

      expect(recorder.log.grep(/SELECT "namespaces"\.\*/)).to be_empty
    end

    context 'when the group belongs to the default Organization' do
      let_it_be(:default_organization) do
        create(:organization, :default) # rubocop:disable Gitlab/RSpec/AvoidCreateDefaultOrganization -- the billing fallback depends on the default Organization
      end

      let_it_be(:default_group) { create(:group, organization: default_organization) }

      it "uses the group's own subscription" do
        create(:gitlab_subscription, :premium, namespace: default_group)

        expect(described_class.for_root_namespace_id(default_group.id)).to eq('premium')
      end
    end

    context 'when the group belongs to a billed Organization' do
      let_it_be(:billed_organization) { create(:organization) }
      let_it_be(:nominated_group) { create(:group, organization: billed_organization) }
      let_it_be(:billed_group) { create(:group, organization: billed_organization) }

      let_it_be(:organization_subscription) do
        create(:gitlab_subscription, :ultimate, namespace: nominated_group)
      end

      let_it_be(:own_subscription) { create(:gitlab_subscription, :premium, namespace: billed_group) }

      before do
        create(:organization_gitlab_subscription, organization: billed_organization,
          gitlab_subscription: organization_subscription)
        stub_feature_flags(organization_billing: billed_organization)
      end

      it "uses the Organization's subscription instead of the group's own subscription" do
        expect(described_class.for_root_namespace_id(billed_group.id)).to eq('ultimate')
      end

      it "uses a personal namespace's own subscription, as actual_plan does" do
        personal_namespace = create(:user_namespace, organization: billed_organization)
        create(:gitlab_subscription, :premium, namespace: personal_namespace)

        expect(described_class.for_root_namespace_id(personal_namespace.id)).to eq('premium')
      end
    end
  end

  describe '.for_user_id' do
    it 'returns free for a requester with no candidate namespace' do
      expect(described_class.for_user_id(user.id)).to eq('free')
    end

    it 'reads the tier of a group the requester is a member of' do
      create(:gitlab_subscription, :premium, namespace: group)
      create(:group_member, :guest, group: group, user: user)

      expect(described_class.for_user_id(user.id)).to eq('premium')
    end

    it 'reduces a subgroup membership to its root ancestor' do
      create(:gitlab_subscription, :ultimate, namespace: group)
      create(:group_member, :developer, group: create(:group, parent: group), user: user)

      expect(described_class.for_user_id(user.id)).to eq('ultimate')
    end

    it 'reduces a project membership to the root namespace' do
      create(:gitlab_subscription, :premium, namespace: group)
      create(:project_member, :developer, project: create(:project, group: group), user: user)

      expect(described_class.for_user_id(user.id)).to eq('premium')
    end

    it 'takes the highest tier when the candidates disagree' do
      premium_group = create(:group)
      create(:gitlab_subscription, :premium, namespace: premium_group)
      create(:gitlab_subscription, :ultimate, namespace: group)
      create(:group_member, :developer, group: premium_group, user: user)
      create(:group_member, :developer, group: group, user: user)

      expect(described_class.for_user_id(user.id)).to eq('ultimate')
    end

    it 'reads the root plan and ignores a subscription attached to the subgroup itself' do
      subgroup = create(:group, parent: group)
      create(:gitlab_subscription, :premium, namespace: group)
      create(:gitlab_subscription, :ultimate, namespace: subgroup)
      create(:group_member, :developer, group: subgroup, user: user)

      expect(described_class.for_user_id(user.id)).to eq('premium')
    end

    # The per-branch examples each populate one branch only, so nothing yet proves
    # the union merges candidates across branches of different kinds.
    it 'takes the highest tier across a membership and a provisioning column' do
      enterprise_user = create(:user)
      premium_group = create(:group)
      create(:gitlab_subscription, :premium, namespace: premium_group)
      create(:gitlab_subscription, :ultimate, namespace: group)
      create(:group_member, :developer, group: premium_group, user: enterprise_user)
      enterprise_user.update!(provisioned_by_group: group)

      expect(described_class.for_user_id(enterprise_user.id)).to eq('ultimate')
    end

    it 'resolves a project bot through the membership it was created with' do
      bot = create(:user, :project_bot)
      create(:gitlab_subscription, :ultimate, namespace: group)
      create(:project_member, :maintainer, project: create(:project, group: group), user: bot)

      expect(described_class.for_user_id(bot.id)).to eq('ultimate')
    end

    it 'ignores a candidate whose subscription carries no plan name uid' do
      uidless_group = create(:group)
      create(:gitlab_subscription, :free, namespace: uidless_group)
      create(:gitlab_subscription, :ultimate, namespace: group)
      create(:group_member, :developer, group: uidless_group, user: user)
      create(:group_member, :developer, group: group, user: user)

      expect(described_class.for_user_id(user.id)).to eq('ultimate')
    end

    it 'ignores the requester personal namespace' do
      requester = create(:user, :with_namespace)
      create(:gitlab_subscription, :ultimate, namespace: requester.namespace)

      expect(described_class.for_user_id(requester.id)).to eq('free')
    end

    context 'when the membership is not an effective one' do
      before do
        create(:gitlab_subscription, :ultimate, namespace: group)
      end

      it 'ignores an access request' do
        create(:group_member, :developer, group: group, user: user, requested_at: Time.current)

        expect(described_class.for_user_id(user.id)).to eq('free')
      end

      it 'ignores a member awaiting seat approval' do
        create(:group_member, :developer, :awaiting, group: group, user: user)

        expect(described_class.for_user_id(user.id)).to eq('free')
      end

      it 'ignores a minimal access member' do
        create(:group_member, :minimal_access, group: group, user: user)

        expect(described_class.for_user_id(user.id)).to eq('free')
      end
    end

    context 'with a service account, which is provisioned without a membership' do
      let_it_be_with_reload(:service_account) { create(:user, :service_account) }

      it 'resolves through provisioned_by_group_id' do
        create(:gitlab_subscription, :premium, namespace: group)
        service_account.update!(provisioned_by_group: create(:group, parent: group))

        expect(described_class.for_user_id(service_account.id)).to eq('premium')
      end

      it 'resolves through provisioned_by_project_id' do
        create(:gitlab_subscription, :ultimate, namespace: group)
        service_account.update!(provisioned_by_project: create(:project, group: group))

        expect(described_class.for_user_id(service_account.id)).to eq('ultimate')
      end
    end

    context 'when the requester reaches a paid namespace only through a share' do
      let_it_be(:invited_group) { create(:group) }

      before do
        create(:gitlab_subscription, :ultimate, namespace: group)
      end

      it 'resolves through a group shared with a group the requester is a member of' do
        create(:group_member, :developer, group: invited_group, user: user)
        create(:group_group_link, shared_group: group, shared_with_group: invited_group)

        expect(described_class.for_user_id(user.id)).to eq('ultimate')
      end

      it 'reduces a shared subgroup to its root ancestor' do
        create(:group_member, :developer, group: invited_group, user: user)
        create(:group_group_link, shared_group: create(:group, parent: group), shared_with_group: invited_group)

        expect(described_class.for_user_id(user.id)).to eq('ultimate')
      end

      it 'resolves through a project shared with a group the requester is a member of' do
        create(:group_member, :developer, group: invited_group, user: user)
        create(:project_group_link, project: create(:project, group: group), group: invited_group)

        expect(described_class.for_user_id(user.id)).to eq('ultimate')
      end

      it 'resolves through a project shared with a subgroup of a group the requester is a member of' do
        create(:group_member, :developer, group: invited_group, user: user)
        invited_subgroup = create(:group, parent: invited_group)
        create(:project_group_link, project: create(:project, group: group), group: invited_subgroup)

        expect(described_class.for_user_id(user.id)).to eq('ultimate')
      end

      it 'resolves through a project shared with a subgroup when the requester is also a member of that subgroup' do
        invited_subgroup = create(:group, parent: invited_group)
        create(:group_member, :developer, group: invited_group, user: user)
        create(:group_member, :developer, group: invited_subgroup, user: user)
        create(:project_group_link, project: create(:project, group: group), group: invited_subgroup)

        expect(described_class.for_user_id(user.id)).to eq('ultimate')
      end

      it 'resolves through a project shared with a group that is shared with a group the requester is a member of' do
        create(:group_member, :developer, group: invited_group, user: user)
        free_shared_group = create(:group)
        create(:group_group_link, shared_group: free_shared_group, shared_with_group: invited_group)
        create(:project_group_link, project: create(:project, group: group), group: free_shared_group)

        expect(described_class.for_user_id(user.id)).to eq('ultimate')
      end

      it 'reduces a shared project in a subgroup to its root ancestor' do
        create(:group_member, :developer, group: invited_group, user: user)
        paid_subgroup = create(:group, parent: group)
        create(:project_group_link, project: create(:project, group: paid_subgroup), group: invited_group)

        expect(described_class.for_user_id(user.id)).to eq('ultimate')
      end

      it 'takes the highest tier across a membership and a share' do
        premium_group = create(:group)
        create(:gitlab_subscription, :premium, namespace: premium_group)
        create(:group_member, :developer, group: premium_group, user: user)
        create(:group_member, :developer, group: invited_group, user: user)
        create(:group_group_link, shared_group: group, shared_with_group: invited_group)

        expect(described_class.for_user_id(user.id)).to eq('ultimate')
      end

      it 'takes the highest tier across a membership and a project share' do
        premium_group = create(:group)
        create(:gitlab_subscription, :premium, namespace: premium_group)
        create(:group_member, :developer, group: premium_group, user: user)
        create(:group_member, :developer, group: invited_group, user: user)
        create(:project_group_link, project: create(:project, group: group), group: invited_group)

        expect(described_class.for_user_id(user.id)).to eq('ultimate')
      end

      it 'keeps an ultimate membership when a share reaches a lower tier' do
        premium_group = create(:group)
        create(:gitlab_subscription, :premium, namespace: premium_group)
        create(:group_member, :developer, group: group, user: user)
        create(:group_member, :developer, group: invited_group, user: user)
        create(:group_group_link, shared_group: premium_group, shared_with_group: invited_group)

        expect(described_class.for_user_id(user.id)).to eq('ultimate')
      end

      it 'ignores an expired group share' do
        create(:group_member, :developer, group: invited_group, user: user)
        create(:group_group_link, shared_group: group, shared_with_group: invited_group, expires_at: 1.day.from_now)
          .update_column(:expires_at, 1.day.ago)

        expect(described_class.for_user_id(user.id)).to eq('free')
      end

      it 'ignores an expired project share' do
        create(:group_member, :developer, group: invited_group, user: user)
        create(:project_group_link, project: create(:project, group: group), group: invited_group,
          expires_at: 1.day.from_now).update_column(:expires_at, 1.day.ago)

        expect(described_class.for_user_id(user.id)).to eq('free')
      end

      it 'ignores a minimal access group share' do
        stub_licensed_features(minimal_access_role: true)
        create(:group_member, :developer, group: invited_group, user: user)
        create(:group_group_link, shared_group: group, shared_with_group: invited_group,
          group_access: Gitlab::Access::MINIMAL_ACCESS)

        expect(described_class.for_user_id(user.id)).to eq('free')
      end

      it 'ignores a project share when the project namespace locks sharing with groups' do
        create(:group_member, :developer, group: invited_group, user: user)
        locked_group = create(:group, parent: group, share_with_group_lock: true)
        create(:project_group_link, project: create(:project, group: locked_group), group: invited_group)

        expect(described_class.for_user_id(user.id)).to eq('free')
      end

      it 'ignores a group share of a subgroup of a group the requester is a member of' do
        create(:group_member, :developer, group: invited_group, user: user)
        create(:group_group_link, shared_group: group, shared_with_group: create(:group, parent: invited_group))

        expect(described_class.for_user_id(user.id)).to eq('free')
      end

      it 'ignores a share when the requester has only requested access to the invited group' do
        create(:group_member, :developer, group: invited_group, user: user, requested_at: Time.current)
        create(:group_group_link, shared_group: group, shared_with_group: invited_group)

        expect(described_class.for_user_id(user.id)).to eq('free')
      end

      it 'resolves shares in a second query' do
        create(:group_member, :developer, group: invited_group, user: user)
        create(:group_group_link, shared_group: group, shared_with_group: invited_group)
        create(:project_group_link, project: create(:project, group: group), group: invited_group)

        expect(plan_query_count { described_class.for_user_id(user.id) }).to eq(2)
      end

      it 'skips the share query when a direct root is already ultimate' do
        create(:group_member, :developer, group: group, user: user)
        create(:group_member, :developer, group: invited_group, user: user)
        create(:group_group_link, shared_group: create(:group), shared_with_group: invited_group)

        expect(plan_query_count { described_class.for_user_id(user.id) }).to eq(1)
      end
    end

    it 'reads the plan, then serves the request store' do
      create(:gitlab_subscription, :ultimate, namespace: group)
      create(:group_member, :developer, group: group, user: user)
      clear_caches

      expect(plan_query_count { described_class.for_user_id(user.id) }).to eq(1)
      expect { described_class.for_user_id(user.id) }.to match_query_count(0)
    end

    it 'runs only the subscription query from before Organization billing while the flag is off for everyone',
      :aggregate_failures do
      allow(::GitlabSubscriptions::OrganizationBilling::OrganizationIds).to receive(:possibly_enabled?)
        .and_return(false)
      create(:gitlab_subscription, :ultimate, namespace: group)
      create(:group_member, :developer, group: group, user: user)
      clear_caches

      recorder = ActiveRecord::QueryRecorder.new do
        expect(described_class.for_user_id(user.id)).to eq('ultimate')
      end

      expect(recorder.log).to contain_exactly(
        /\ASELECT DISTINCT "gitlab_subscriptions"\."hosted_plan_name_uid" FROM "gitlab_subscriptions"/
      )
      expect(recorder.log.grep(/organizations/)).to be_empty
    end

    it 'serves a later request from Rails.cache, not just the request store', :aggregate_failures do
      create(:gitlab_subscription, :premium, namespace: group)
      create(:group_member, :developer, group: group, user: user)
      clear_caches
      described_class.for_user_id(user.id)

      ::Gitlab::SafeRequestStore.clear!

      expect { described_class.for_user_id(user.id) }.to match_query_count(0)
      expect(described_class.for_user_id(user.id)).to eq('premium')
    end

    it 'loads no user record and inserts no subscription row the way actual_plan would' do
      create(:group_member, :developer, group: group, user: user)
      clear_caches

      recorder = ActiveRecord::QueryRecorder.new { described_class.for_user_id(user.id) }

      expect(recorder.log.grep(/FROM "users"/)).to be_empty
      expect(recorder.log.grep(/INSERT INTO "gitlab_subscriptions"/)).to be_empty
    end

    it 'caches for ten minutes under a key named for the user, guarding the expiry stampede' do
      expect(Rails.cache).to receive(:fetch).with(
        "plan_tier:user:#{user.id}", expires_in: 10.minutes, race_condition_ttl: 10.seconds
      ).and_call_original

      described_class.for_user_id(user.id)
    end

    it 'returns free for a nil id without caching' do
      expect(Rails.cache).not_to receive(:fetch)

      expect(described_class.for_user_id(nil)).to eq('free')
    end

    context 'when the group belongs to the default Organization' do
      let_it_be(:default_organization) do
        create(:organization, :default) # rubocop:disable Gitlab/RSpec/AvoidCreateDefaultOrganization -- the billing fallback depends on the default Organization
      end

      let_it_be(:default_group) { create(:group, organization: default_organization) }

      it "uses the group's own subscription without expanding the candidates for the Organizations",
        :aggregate_failures do
        create(:gitlab_subscription, :premium, namespace: default_group)
        create(:group_member, :developer, group: default_group, user: user)

        recorder = ActiveRecord::QueryRecorder.new do
          expect(described_class.for_user_id(user.id)).to eq('premium')
        end

        expect(recorder.log.grep(/FROM "organizations"/).grep(/members/)).to be_empty
      end
    end

    context 'when the user is a member of a group in a billed Organization' do
      let_it_be(:billed_organization) { create(:organization) }
      let_it_be(:nominated_group) { create(:group, organization: billed_organization) }
      let_it_be(:billed_group) { create(:group, organization: billed_organization) }

      let_it_be(:organization_subscription) do
        create(:gitlab_subscription, :ultimate, namespace: nominated_group)
      end

      let_it_be(:own_subscription) { create(:gitlab_subscription, :premium, namespace: billed_group) }

      before do
        create(:organization_gitlab_subscription, organization: billed_organization,
          gitlab_subscription: organization_subscription)
        create(:group_member, :developer, group: billed_group, user: user)
        stub_feature_flags(organization_billing: billed_organization)
      end

      it "uses the Organization's subscription instead of the group's own subscription" do
        expect(described_class.for_user_id(user.id)).to eq('ultimate')
      end

      it "uses the own subscription of a personal namespace reached through a project membership" do
        personal_namespace = create(:user_namespace, organization: billed_organization)
        create(:gitlab_subscription, :premium, namespace: personal_namespace)
        project_member = create(:user)
        create(:project, namespace: personal_namespace).add_developer(project_member)

        expect(described_class.for_user_id(project_member.id)).to eq('premium')
      end
    end

    context 'when the user has candidates in two Organizations' do
      let_it_be(:billed_organization) { create(:organization) }
      let_it_be(:disabled_organization) { create(:organization) }
      let_it_be(:billed_group) { create(:group, organization: billed_organization) }
      let_it_be(:disabled_group) { create(:group, organization: disabled_organization) }

      before do
        [
          [billed_organization, :premium],
          [disabled_organization, :ultimate]
        ].each do |organization, plan|
          nominated_group = create(:group, organization: organization)
          organization_subscription = create(:gitlab_subscription, plan, namespace: nominated_group)
          create(:organization_gitlab_subscription, organization: organization,
            gitlab_subscription: organization_subscription)
        end

        create(:gitlab_subscription, :free, namespace: billed_group)
        create(:gitlab_subscription, :free, namespace: disabled_group)
        create(:group_member, :developer, group: billed_group, user: user)
        create(:group_member, :developer, group: disabled_group, user: user)
        stub_feature_flags(organization_billing: billed_organization)
      end

      # Ultimate would mean the disabled Organization's subscription was applied; free would mean the
      # billed one's was not.
      it "applies only the billed Organization's subscription" do
        expect(described_class.for_user_id(user.id)).to eq('premium')
      end
    end

    context 'when the user reaches a billed Organization through a group share' do
      let_it_be(:billed_organization) { create(:organization) }
      let_it_be(:nominated_group) { create(:group, organization: billed_organization) }
      let_it_be(:shared_group) { create(:group, organization: billed_organization) }
      let_it_be(:invited_group) { create(:group) }

      let_it_be(:organization_subscription) do
        create(:gitlab_subscription, :ultimate, namespace: nominated_group)
      end

      before do
        create(:organization_gitlab_subscription, organization: billed_organization,
          gitlab_subscription: organization_subscription)
        create(:gitlab_subscription, :premium, namespace: shared_group)
        create(:group_member, :developer, group: invited_group, user: user)
        create(:group_group_link, shared_group: shared_group, shared_with_group: invited_group)
        stub_feature_flags(organization_billing: billed_organization)
      end

      it "uses the shared group's Organization subscription" do
        expect(described_class.for_user_id(user.id)).to eq('ultimate')
      end

      it 'expands the share candidates once', :aggregate_failures do
        recorder = ActiveRecord::QueryRecorder.new do
          expect(described_class.for_user_id(user.id)).to eq('ultimate')
        end

        expect(recorder.log.grep(/group_group_links/).size).to eq(1)
      end

      it 'reads the Organizations once, from the link table', :aggregate_failures do
        recorder = ActiveRecord::QueryRecorder.new do
          expect(described_class.for_user_id(user.id)).to eq('ultimate')
        end

        organization_queries = recorder.log.grep(/FROM "organizations"/)
        expect(organization_queries.size).to eq(1)
        expect(organization_queries.first).to include('organization_gitlab_subscriptions')
      end

      it 'uses the own subscriptions when no linked Organization is billed' do
        stub_feature_flags(organization_billing: create(:organization))

        expect(described_class.for_user_id(user.id)).to eq('premium')
      end
    end

    context 'when a provisioned group belongs to a billed Organization' do
      let_it_be(:billed_organization) { create(:organization) }
      let_it_be(:nominated_group) { create(:group, organization: billed_organization) }
      let_it_be(:billed_group) { create(:group, organization: billed_organization) }
      let_it_be_with_reload(:service_account) { create(:user, :service_account) }

      let_it_be(:organization_subscription) do
        create(:gitlab_subscription, :ultimate, namespace: nominated_group)
      end

      before do
        create(:organization_gitlab_subscription, organization: billed_organization,
          gitlab_subscription: organization_subscription)
        create(:gitlab_subscription, :premium, namespace: billed_group)
        service_account.update!(provisioned_by_group: billed_group)
        stub_feature_flags(organization_billing: billed_organization)
      end

      it "uses the provisioned group's Organization subscription" do
        expect(described_class.for_user_id(service_account.id)).to eq('ultimate')
      end
    end
  end

  describe '.expire_for_user' do
    let_it_be(:other_user) { create(:user) }

    def cached(key)
      Rails.cache.read(key)
    end

    it 'deletes the cached tier for that user' do
      described_class.for_user_id(user.id)

      expect { described_class.expire_for_user(user.id) }
        .to change { cached("plan_tier:user:#{user.id}") }.from('free').to(nil)
    end

    it 'deletes the SafeRequest tier for that user' do
      described_class.for_user_id(user.id)

      expect { described_class.expire_for_user(user.id) }
        .to change { ::Gitlab::SafeRequestStore.read("plan_tier:user:#{user.id}") }.from('free').to(nil)
    end

    it "leaves other users' and namespaces' cached tiers alone", :aggregate_failures do
      described_class.for_user_id(other_user.id)
      described_class.for_root_namespace_id(group.id)

      described_class.expire_for_user(user.id)

      expect(cached("plan_tier:user:#{other_user.id}")).to eq('free')
      expect(cached("plan_tier:namespace:#{group.id}")).to eq('free')
    end

    it 'does nothing when nothing was cached' do
      expect { described_class.expire_for_user(user.id) }.not_to raise_error
    end

    # create(:group_member) fires the Member hook itself, so the stale entry is
    # written back by hand to prove expire_for_user on its own.
    it 'makes the next request read a membership added after Free was cached', :aggregate_failures do
      create(:gitlab_subscription, :ultimate, namespace: group)
      create(:group_member, :developer, group: group, user: user)
      clear_caches
      Rails.cache.write("plan_tier:user:#{user.id}", 'free')

      expect(described_class.for_user_id(user.id)).to eq('free') # stale: this is the bug

      described_class.expire_for_user(user.id)

      expect(described_class.for_user_id(user.id)).to eq('ultimate')
    end
  end

  describe 'lookup metrics', :prometheus do
    # Read, never register: registering here would win the race with the model
    # and put the spec's own docstring on the production counter.
    def counter_value(subject, result)
      counter = ::Gitlab::Metrics.client.get(:gitlab_plan_tier_lookups_total)

      counter ? counter.get({ subject: subject, result: result }).to_i : 0
    end

    it 'counts a miss when the lookup reaches the database' do
      clear_caches

      expect { described_class.for_user_id(user.id) }
        .to change { counter_value(:user, :miss) }.by(1)
        .and not_change { counter_value(:user, :hit) }
    end

    it 'counts a hit when the request store answers' do
      described_class.for_user_id(user.id)

      expect { described_class.for_user_id(user.id) }
        .to change { counter_value(:user, :hit) }.by(1)
        .and not_change { counter_value(:user, :miss) }
    end

    it 'counts a hit when only the request store was cleared' do
      described_class.for_user_id(user.id)
      ::Gitlab::SafeRequestStore.clear!

      expect { described_class.for_user_id(user.id) }
        .to change { counter_value(:user, :hit) }.by(1)
        .and not_change { counter_value(:user, :miss) }
    end

    it 'labels a namespace lookup with its own subject' do
      clear_caches

      expect { described_class.for_root_namespace_id(group.id) }
        .to change { counter_value(:namespace, :miss) }.by(1)
        .and not_change { counter_value(:user, :miss) }
    end

    # Counting these would inflate the hit ratio with lookups that never ran.
    it 'counts nothing when the id is nil', :aggregate_failures do
      expect { described_class.for_user_id(nil) }
        .to not_change { counter_value(:user, :hit) }
        .and not_change { counter_value(:user, :miss) }

      expect { described_class.for_root_namespace_id(nil) }
        .to not_change { counter_value(:namespace, :hit) }
        .and not_change { counter_value(:namespace, :miss) }
    end
  end
end
