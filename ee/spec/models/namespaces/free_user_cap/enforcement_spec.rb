# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Namespaces::FreeUserCap::Enforcement, :saas, feature_category: :seat_cost_management do
  let_it_be_with_refind(:namespace) { create(:group_with_plan, :private, plan: :free_plan) }

  let(:dashboard_limit_enabled) { true }

  before do
    stub_ee_application_setting(dashboard_limit_enabled: dashboard_limit_enabled)
  end

  describe '#over_limit?' do
    let(:free_plan_members_count) { Namespaces::FreeUserCap.dashboard_limit + 1 }

    subject(:over_limit?) { described_class.new(namespace).over_limit? }

    before do
      allow(::Namespaces::FreeUserCap::UsersFinder).to receive(:count).and_return({ user_ids: free_plan_members_count })
    end

    context 'when under the number of free users limit' do
      let(:free_plan_members_count) { Namespaces::FreeUserCap.dashboard_limit - 1 }

      it { is_expected.to be false }
    end

    context 'when at the same number as the free users limit' do
      let(:free_plan_members_count) { Namespaces::FreeUserCap.dashboard_limit }

      it { is_expected.to be false }
    end

    context 'when over the number of free users limit' do
      context 'when it is a free plan' do
        it { is_expected.to be true }

        context 'when the namespace is not a group' do
          let_it_be(:namespace) do
            namespace = create(:user).namespace
            create(:gitlab_subscription, hosted_plan: create(:free_plan), namespace: namespace)
            namespace
          end

          it { is_expected.to be false }
        end

        context 'when the namespace is public' do
          before do
            namespace.update!(visibility_level: Gitlab::VisibilityLevel::PUBLIC)
          end

          it { is_expected.to be false }
        end

        context 'when the namespace qualifies for pre-enforcement' do
          before do
            allow_next_instance_of(::Namespaces::FreeUserCap::PreEnforcement, namespace) do |instance|
              allow(instance).to receive(:qualifies?).and_return(true)
            end
          end

          it { is_expected.to be false }
        end
      end

      context 'when it is a non free plan' do
        let_it_be(:namespace) { create(:group_with_plan, plan: :ultimate_plan) }

        it { is_expected.to be false }
      end

      context 'when no plan exists' do
        let_it_be(:namespace) { create(:group, :private) }

        it { is_expected.to be true }

        context 'when namespace is public' do
          let_it_be(:namespace) { create(:group, :public) }

          it { is_expected.to be false }
        end
      end

      context 'when dashboard_limit_enabled is false' do
        let(:dashboard_limit_enabled) { false }

        it { is_expected.to be false }
      end
    end
  end

  describe '#reached_limit?' do
    let(:free_plan_members_count) { Namespaces::FreeUserCap.dashboard_limit + 1 }

    subject(:reached_limit?) { described_class.new(namespace).reached_limit? }

    before do
      allow(::Namespaces::FreeUserCap::UsersFinder).to receive(:count).and_return({ user_ids: free_plan_members_count })
    end

    context 'when under the number of free users limit' do
      let(:free_plan_members_count) { Namespaces::FreeUserCap.dashboard_limit - 1 }

      it { is_expected.to be false }
    end

    context 'when at the same number as the free users limit' do
      let(:free_plan_members_count) { Namespaces::FreeUserCap.dashboard_limit }

      it { is_expected.to be true }
    end

    context 'when over the number of free users limit' do
      context 'when it is a free plan' do
        it { is_expected.to be true }

        context 'when the namespace is not a group' do
          let_it_be(:namespace) do
            namespace = create(:user).namespace
            create(:gitlab_subscription, hosted_plan: create(:free_plan), namespace: namespace)
            namespace
          end

          it { is_expected.to be false }
        end
      end

      context 'when it is a non free plan' do
        let_it_be(:namespace) { create(:group_with_plan, plan: :ultimate_plan) }

        it { is_expected.to be false }
      end

      context 'when no plan exists' do
        let_it_be(:namespace) { create(:group, :private) }

        it { is_expected.to be true }

        context 'when namespace is public' do
          let_it_be(:namespace) { create(:group, :public) }

          it { is_expected.to be false }
        end
      end

      context 'when dashboard_limit_enabled is false' do
        let(:dashboard_limit_enabled) { false }

        it { is_expected.to be false }
      end
    end
  end

  describe '#at_limit?' do
    let(:free_plan_members_count) { Namespaces::FreeUserCap.dashboard_limit }

    subject(:at_limit?) { described_class.new(namespace).at_limit? }

    before do
      stub_ee_application_setting(dashboard_limit: 3)
      allow(::Namespaces::FreeUserCap::UsersFinder).to receive(:count).and_return({ user_ids: free_plan_members_count })
    end

    context 'when under the dashboard_limit' do
      let(:free_plan_members_count) { 2 }

      it { is_expected.to be false }
    end

    context 'when at the dashboard_limit' do
      let(:free_plan_members_count) { 3 }

      it { is_expected.to be true }
    end

    context 'when over the dashboard_limit' do
      let(:free_plan_members_count) { 4 }

      it { is_expected.to be false }
    end
  end

  describe '#seat_available?' do
    let(:free_plan_members_count) { Namespaces::FreeUserCap.dashboard_limit + 1 }
    let_it_be(:user) { create(:user) }

    subject(:seat_available?) { described_class.new(namespace).seat_available?(user) }

    before do
      allow(::Namespaces::FreeUserCap::UsersFinder).to receive(:count).and_return({ user_ids: free_plan_members_count })
    end

    shared_examples 'user is an already existing member in the namespace' do
      before do
        build(:group_member, :owner, source: namespace, user: user).tap do |record|
          record.save!(validate: false)
        end
      end

      it { is_expected.to be true }
    end

    context 'when the user is a service account' do
      let(:user) { build_stubbed(:service_account) }

      it { is_expected.to be true }
    end

    context 'when under the number of free users limit' do
      let(:free_plan_members_count) { Namespaces::FreeUserCap.dashboard_limit - 1 }

      it { is_expected.to be true }

      context 'when invoked with request cache', :request_store do
        it 'responds correctly between calls when no seats are exhausted' do
          expect(described_class.new(namespace).seat_available?(user)).to be(true)

          allow(::Namespaces::FreeUserCap::UsersFinder)
            .to receive(:count).and_return({ user_ids: Namespaces::FreeUserCap.dashboard_limit })

          expect(described_class.new(namespace).seat_available?(user)).to be(false)
        end
      end
    end

    context 'when at the same number as the free users limit' do
      let(:free_plan_members_count) { Namespaces::FreeUserCap.dashboard_limit }

      it { is_expected.to be false }

      it_behaves_like 'user is an already existing member in the namespace'
    end

    context 'when over the number of free users limit' do
      context 'when it is a free plan' do
        it { is_expected.to be false }

        it_behaves_like 'user is an already existing member in the namespace'

        context 'when the namespace is not a group' do
          let_it_be(:namespace) do
            namespace = create(:user).namespace
            create(:gitlab_subscription, hosted_plan: create(:free_plan), namespace: namespace)
            namespace
          end

          it { is_expected.to be true }
        end
      end

      context 'when it is a non free plan' do
        let_it_be(:namespace) { create(:group_with_plan, plan: :ultimate_plan) }

        it { is_expected.to be true }
      end

      context 'when no plan exists' do
        let_it_be(:namespace) { create(:group, :private) }

        it { is_expected.to be false }

        context 'when namespace is public' do
          let_it_be(:namespace) { create(:group, :public) }

          it { is_expected.to be true }
        end
      end

      context 'when dashboard_limit_enabled is false' do
        let(:dashboard_limit_enabled) { false }

        it { is_expected.to be true }
      end
    end
  end

  describe '#enforce_cap?' do
    subject(:enforce_cap?) { described_class.new(namespace).enforce_cap? }

    context 'when it is a free plan' do
      it { is_expected.to be true }

      context 'when namespace is public' do
        let_it_be(:namespace) { create(:group, :public) }

        it { is_expected.to be false }
      end
    end

    context 'when it is a non free plan' do
      let_it_be(:namespace) { create(:group_with_plan, plan: :ultimate_plan) }

      it { is_expected.to be false }
    end

    context 'when no plan exists' do
      let_it_be(:namespace) { create(:group, :private) }

      it { is_expected.to be true }

      context 'when namespace is public' do
        let_it_be(:namespace) { create(:group, :public) }

        it { is_expected.to be false }
      end
    end

    context 'when dashboard_limit_enabled is false' do
      let(:dashboard_limit_enabled) { false }

      it { is_expected.to be false }
    end

    context 'with storage limit considerations' do
      let(:disable_storage_check?) { false }

      subject(:test_class) do
        Class.new(described_class) do
          private

          def feature_enabled?
            true
          end
        end
      end

      before do
        stub_feature_flags(free_user_cap_without_storage_check: disable_storage_check?)
      end

      it 'is enforced when below storage limit' do
        expect(test_class.new(namespace)).to be_enforce_cap
      end

      context 'when above storage limit' do
        before_all do
          limit = 100
          create(:plan_limits, plan: namespace.gitlab_subscription.hosted_plan, storage_size_limit: limit)
          create(:namespace_root_storage_statistics, namespace: namespace, storage_size: (limit + 1).megabytes)
        end

        it 'is not enforced' do
          expect(test_class.new(namespace)).not_to be_enforce_cap
        end

        context 'with storage check disabled' do
          let(:disable_storage_check?) { true }

          it 'is enforced' do
            expect(test_class.new(namespace)).to be_enforce_cap
          end
        end
      end
    end

    context 'when invoked with request cache', :request_store do
      subject(:test_class) do
        Class.new(described_class) do
          private

          def feature_enabled?
            true
          end
        end
      end

      before do
        test_class.new(namespace).enforce_cap?
      end

      it 'enforces cap' do
        expect(test_class.new(namespace)).to be_enforce_cap
      end

      it 'does not perform extra work when enforce_cap has been invoked before' do
        expect(::Gitlab::CurrentSettings).not_to receive(:dashboard_limit_enabled?)

        test_class.new(namespace).enforce_cap?
      end

      it 'benchmarks with and without cache' do
        # Run with:
        #   BENCHMARK=1 rspec ee/spec/models/namespaces/free_user_cap/enforcement_spec.rb
        skip('Skipped. To run set env variable BENCHMARK=1') unless ENV.key?('BENCHMARK')

        require 'benchmark/ips'

        puts "\n--> Benchmarking enforce cap with request caching and without\n"

        Benchmark.ips do |x|
          x.report('without cache') do
            test_class.new(namespace).enforce_cap?(cache: false)
          end
          x.report('with cache') do
            test_class.new(namespace).enforce_cap?(cache: true)
          end
          x.compare!
        end
      end
    end
  end

  describe '#close_to_dashboard_limit?' do
    let(:free_plan_members_count) { 1 }

    subject(:close_to_dashboard_limit?) { described_class.new(namespace).close_to_dashboard_limit? }

    before do
      allow(::Namespaces::FreeUserCap::UsersFinder).to receive(:count).and_return({ user_ids: free_plan_members_count })
      stub_ee_application_setting(dashboard_limit: 3)
    end

    context 'when far below the dashboard limit' do
      let(:free_plan_members_count) { 0 }

      it { is_expected.to be false }
    end

    context 'when close to the dashboard limit' do
      let(:free_plan_members_count) { 1 }

      it { is_expected.to be true }
    end

    context 'when at dashboard_limit' do
      let(:free_plan_members_count) { 3 }

      it { is_expected.to be false }
    end

    context 'when over the dashboard_limit' do
      let(:free_plan_members_count) { 4 }

      it { is_expected.to be false }
    end
  end

  describe '#remaining_seats' do
    subject(:remaining_seats) { described_class.new(namespace).remaining_seats }

    before do
      allow(::Namespaces::FreeUserCap::UsersFinder).to receive(:count).and_return({ user_ids: free_plan_members_count })
      stub_ee_application_setting(dashboard_limit: 2)
    end

    context 'when under the number of free users limit' do
      let(:free_plan_members_count) { 1 }

      it { is_expected.to eq(1) }
    end

    context 'when at the number of free users limit' do
      let(:free_plan_members_count) { 2 }

      it { is_expected.to eq(0) }
    end

    context 'when over the number of free users limit' do
      let(:free_plan_members_count) { 3 }

      it { is_expected.to eq(0) }
    end
  end

  describe '#git_check_over_limit!' do
    let(:free_plan_members_count) { Namespaces::FreeUserCap.dashboard_limit + 1 }

    subject(:git_check_over_limit!) { described_class.new(namespace).git_check_over_limit!(StandardError) }

    before do
      allow(::Namespaces::FreeUserCap::UsersFinder).to receive(:count).and_return({ user_ids: free_plan_members_count })
    end

    context 'when not over the user limit' do
      let(:free_plan_members_count) { Namespaces::FreeUserCap.dashboard_limit - 1 }

      it { is_expected.to be_nil }
    end

    context 'when over the user limit' do
      let(:over_user_limit_message) { /Your top-level group is over the user limit/ }

      it 'raises an error for over user limit' do
        expect { git_check_over_limit! }.to raise_error(StandardError, over_user_limit_message)
      end
    end
  end

  describe '#users_count' do
    subject(:users_count) { described_class.new(namespace).users_count }

    it { is_expected.to eq(0) }

    context 'with database limit considerations' do
      before do
        stub_ee_application_setting(dashboard_limit: 1)
      end

      it 'provides the limit to the finder that is 1 more than the enforcement limit setting' do
        expect(::Namespaces::FreeUserCap::UsersFinder).to receive(:count).with(namespace, 2).and_call_original

        users_count
      end
    end

    context 'when invoked with request cache', :request_store do
      it 'caches the result for the same namespace' do
        expect(users_count).to eq(0)

        namespace.add_developer(create(:user))

        expect(users_count).to eq(0)
      end

      it 'does not cache the result for the same namespace' do
        instance = described_class.new(namespace)

        expect(instance.users_count(cache: false)).to eq(0)

        stub_ee_application_setting(dashboard_limit: 1)
        namespace.add_developer(create(:user))

        expect(instance.users_count(cache: false)).to eq(1)
      end
    end
  end

  context 'with users who are only in the Organization', :aggregate_failures do
    subject(:enforcement) { described_class.new(namespace) }

    let_it_be(:organization) { namespace.organization }
    let_it_be(:organization_owner) { create(:organization_user, :owner, organization: organization).user }
    let_it_be(:group_members) { create_list(:user, 2, organizations: [organization]) }
    let_it_be(:organization_only_users) { create_list(:user, 2, organizations: []) }

    before_all do
      group_members.each { |user| namespace.add_developer(user) }
      organization_only_users.each { |user| add_to_organization(user) }
    end

    before do
      stub_ee_application_setting(dashboard_limit: 2)
    end

    def add_to_organization(user)
      response = Organizations::OrganizationUsers::CreateService.new(
        organization,
        current_user: organization_owner,
        params: { username: user.username, user_type: :default }
      ).execute

      raise "Adding #{user.username} to the organization failed: #{response.errors}" unless response.success?
    end

    it 'counts only group members, not Organization-only users' do
      expect(enforcement.users_count).to eq(2)
      expect(namespace.billed_user_ids[:user_ids]).to match_array(group_members.map(&:id))
    end

    it 'counts them once they become group members' do
      namespace.members.find_by!(user_id: group_members.last.id).destroy!
      member = namespace.add_developer(organization_only_users.first)

      expect(member).to be_persisted
      expect(enforcement.users_count).to eq(2)
      expect(namespace.billed_user_ids[:user_ids]).to include(organization_only_users.first.id)
      expect(namespace.billed_user_ids[:user_ids]).not_to include(organization_only_users.last.id)
    end

    it 'blocks adding another as a group member while the group is at the cap' do
      member = namespace.add_developer(organization_only_users.first)

      expect(member).not_to be_persisted
      expect(member.errors[:base]).to contain_exactly(
        format(
          _("cannot be added since you've reached your %{free_limit} member limit for %{namespace_name}"),
          free_limit: 2, namespace_name: namespace.name
        )
      )
      expect(enforcement.seat_available?(organization_only_users.first)).to be(false)
    end
  end

  describe '#over_from_adding_users?' do
    using RSpec::Parameterized::TableSyntax

    before do
      stub_ee_application_setting(dashboard_limit: 3)
    end

    subject(:over_from_adding_users?) { described_class.new(namespace).over_from_adding_users?([]) }

    context 'with all variations' do
      where(:current_users_count, :count_without_added_members, :result) do
        3 | 0 | false
        5 | 4 | false
        5 | 3 | true
        5 | 2 | true
        3 | 3 | false
      end

      with_them do
        before do
          allow(::Namespaces::FreeUserCap::UsersFinder).to receive(:count).and_return({ user_ids: current_users_count })
          allow(::Namespaces::FreeUserCap::UsersWithoutAddedMembersFinder)
            .to receive(:count).and_return(count_without_added_members)
        end

        it { is_expected.to be result }
      end
    end

    context 'when namespace is over limit' do
      before do
        allow(::Namespaces::FreeUserCap::UsersFinder).to receive(:count).and_return({ user_ids: 4 })
      end

      it 'logs the count' do
        allow(::Namespaces::FreeUserCap::UsersWithoutAddedMembersFinder).to receive(:count).and_return(2)

        expect(Gitlab::AppLogger).to receive(:info).with(
          message: 'Over from adding users calculation',
          class: described_class.name,
          namespace_id: namespace.id,
          count: 2)

        over_from_adding_users?
      end
    end

    context 'when namespace is not over the limit' do
      before do
        allow(::Namespaces::FreeUserCap::UsersFinder).to receive(:count).and_return({ user_ids: 3 })
      end

      it 'does not log the count' do
        expect(Gitlab::AppLogger).not_to receive(:info)

        over_from_adding_users?
      end
    end
  end
end
