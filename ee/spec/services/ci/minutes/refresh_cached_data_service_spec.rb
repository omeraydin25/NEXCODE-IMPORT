# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ci::Minutes::RefreshCachedDataService, feature_category: :hosted_runners do
  include AfterNextHelpers

  let_it_be(:group) { create(:group) }
  let_it_be(:subgroup) { create(:group, parent: group) }
  let_it_be(:project_1) { create(:project, group: group) }
  let_it_be(:root_namespace) { group }
  let_it_be(:build_1) { create(:ci_build, :pending, project: project_1) }
  let_it_be(:build_2) { create(:ci_build, :pending) }
  let_it_be(:pending_build_1) { create(:ci_pending_build, build: build_1, project: build_1.project, minutes_exceeded: true) }
  let_it_be(:pending_build_2) { create(:ci_pending_build, build: build_2, project: build_2.project, minutes_exceeded: true) }

  describe '#execute' do
    subject { described_class.new(root_namespace).execute }

    context 'when root_namespace is nil' do
      let(:root_namespace) { nil }

      it 'does nothing' do
        expect { subject }.not_to raise_error

        expect_next(::Gitlab::Ci::Minutes::CachedQuota).not_to receive(:expire!)

        expect(pending_build_1.reload.minutes_exceeded).to be_truthy
        expect(pending_build_2.reload.minutes_exceeded).to be_truthy
      end
    end

    context 'when user purchases more compute minutes for a given namespace' do
      before do
        allow_next_instance_of(::Ci::Minutes::Usage) do |instance|
          allow(instance).to receive(:minutes_used_up?).and_return(false)
        end
      end

      it 'updates relevant pending builds' do
        subject

        expect(pending_build_1.reload.minutes_exceeded).to be_falsey
        expect(pending_build_2.reload.minutes_exceeded).to be_truthy
      end

      context 'when running multiple updates' do
        before do
          stub_const("#{described_class}::BATCH_SIZE", 1)
        end

        it 'runs 2 SQL update queries' do
          sql_queries = ActiveRecord::QueryRecorder.new { subject }.log
          update_queries_number = sql_queries.inject(0) do |result, query|
            result += 1 if query.start_with?("UPDATE")
            result
          end

          expect(update_queries_number).to eq(2)
          expect(pending_build_1.reload.minutes_exceeded).to be_falsey
          expect(pending_build_2.reload.minutes_exceeded).to be_truthy
        end
      end

      it 'expires the CachedQuota' do
        expect_next(::Gitlab::Ci::Minutes::CachedQuota).to receive(:expire!)

        subject
      end
    end

    context 'when the namespace is in a billed Organization', :saas do
      let_it_be(:billed_organization) { create(:organization) }
      let_it_be_with_refind(:nominated_group) do
        create(:group, organization: billed_organization, shared_runners_minutes_limit: 1_000)
      end

      let_it_be_with_refind(:other_group) { create(:group, organization: billed_organization) }
      let_it_be(:other_subgroup) { create(:group, parent: other_group) }
      let_it_be(:unbilled_organization_group) { create(:group, organization: create(:organization)) }

      # Must exist before the pending builds, whose setup would otherwise create the nominated group's subscription.
      let_it_be(:organization_gitlab_subscription) do
        create(:organization_gitlab_subscription, organization: billed_organization,
          gitlab_subscription: create(:gitlab_subscription, namespace: nominated_group))
      end

      let_it_be_with_refind(:nominated_pending_build) { create_pending_build(nominated_group) }
      let_it_be_with_refind(:other_subgroup_pending_build) { create_pending_build(other_subgroup) }
      let_it_be_with_refind(:unbilled_organization_pending_build) { create_pending_build(unbilled_organization_group) }

      let(:pending_builds) do
        [nominated_pending_build, other_subgroup_pending_build, unbilled_organization_pending_build]
      end

      def create_pending_build(namespace)
        project = create(:project, namespace: namespace)
        build = create(:ci_build, :pending, project: project)

        create(:ci_pending_build, build: build, project: project, minutes_exceeded: true)
      end

      def set_minutes_exceeded(value)
        pending_builds.each { |pending_build| pending_build.update_column(:minutes_exceeded, value) }
      end

      def record_usage(nominated_minutes:, other_minutes:)
        create(:ci_namespace_monthly_usage, namespace: nominated_group, amount_used: nominated_minutes)
        create(:ci_namespace_monthly_usage, namespace: other_group, amount_used: other_minutes)
      end

      context 'when organization_billing is enabled for the Organization' do
        before do
          stub_feature_flags(organization_billing: billed_organization)
        end

        context 'when the pooled usage is under the limit' do
          before do
            record_usage(nominated_minutes: 300, other_minutes: 300)
            set_minutes_exceeded(true)
          end

          it 'unblocks pending builds across every top-level group of the Organization' do
            described_class.new(nominated_group).execute

            expect(nominated_pending_build.reload.minutes_exceeded).to be(false)
            expect(other_subgroup_pending_build.reload.minutes_exceeded).to be(false)
            expect(unbilled_organization_pending_build.reload.minutes_exceeded).to be(true)
          end
        end

        context 'when a top-level group is mid-transfer and its subgroups keep their old organization_id' do
          let_it_be(:arriving_group) { create(:group, organization: billed_organization) }
          let_it_be(:arriving_subgroup) { create(:group, parent: arriving_group) }
          let_it_be(:leaving_group) { create(:group, organization: create(:organization)) }
          let_it_be(:leaving_subgroup) { create(:group, parent: leaving_group) }

          let_it_be_with_refind(:arriving_subgroup_pending_build) { create_pending_build(arriving_subgroup) }
          let_it_be_with_refind(:leaving_subgroup_pending_build) { create_pending_build(leaving_subgroup) }

          before_all do
            ::Group.id_in(arriving_subgroup.id).update_all(organization_id: unbilled_organization_group.organization_id)
            ::Group.id_in(leaving_subgroup.id).update_all(organization_id: billed_organization.id)
          end

          before do
            record_usage(nominated_minutes: 300, other_minutes: 300)
          end

          it "refreshes the subgroups under the pool's top-level groups" do
            described_class.new(nominated_group).execute

            expect(arriving_subgroup_pending_build.reload.minutes_exceeded).to be(false)
            expect(leaving_subgroup_pending_build.reload.minutes_exceeded).to be(true)
          end
        end

        context 'when the pooled usage is over the limit' do
          before do
            record_usage(nominated_minutes: 600, other_minutes: 500)
            set_minutes_exceeded(false)
          end

          it 'updates only the pending builds of the namespaces in the pool' do
            expect(::Ci::PendingBuild).to receive(:where)
              .with(namespace: satisfy { |ids| ids.all?(Integer) })
              .and_call_original

            described_class.new(nominated_group).execute
          end

          it 'blocks pending builds across every top-level group of the Organization' do
            described_class.new(nominated_group).execute

            expect(nominated_pending_build.reload.minutes_exceeded).to be(true)
            expect(other_subgroup_pending_build.reload.minutes_exceeded).to be(true)
            expect(unbilled_organization_pending_build.reload.minutes_exceeded).to be(false)
          end
        end

        it 'expires the cached balance shared by the Organization', :clean_gitlab_redis_shared_state do
          cache_key = ::Gitlab::Ci::Minutes::CachedQuota.new(other_group).cache_key
          ::Gitlab::Redis::SharedState.with { |redis| redis.set(cache_key, 80.0, ex: 20) }

          described_class.new(nominated_group).execute

          ::Gitlab::Redis::SharedState.with do |redis|
            expect(redis.exists?(cache_key)).to be(false)
          end
        end
      end

      context 'when organization_billing is disabled' do
        before do
          stub_feature_flags(organization_billing: false)
          record_usage(nominated_minutes: 300, other_minutes: 300)
          set_minutes_exceeded(true)
        end

        it 'unblocks only the pending builds of the namespace itself' do
          described_class.new(nominated_group).execute

          expect(nominated_pending_build.reload.minutes_exceeded).to be(false)
          expect(other_subgroup_pending_build.reload.minutes_exceeded).to be(true)
          expect(unbilled_organization_pending_build.reload.minutes_exceeded).to be(true)
        end
      end
    end
  end
end
