# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ServiceDesk::ExternalParticipantLimiter, :saas_gitlab_com_subscriptions,
  :clean_gitlab_redis_rate_limiting, :request_store, feature_category: :service_desk do
  using RSpec::Parameterized::TableSyntax

  let_it_be_with_reload(:group) { create(:group_with_plan, plan: :free_plan) }
  let_it_be_with_refind(:project) { create(:project, group: group) }

  let(:limiter) { described_class.new(project) }

  def add_emails(count, limiter: self.limiter)
    Array.new(count) { |i| limiter.allow?("user#{i}@example.com") }
  end

  describe '#allow?' do
    where(:plan, :daily_limit) do
      :free_plan                         | 20
      :premium_trial_plan                | 20
      :ultimate_trial_plan               | 20
      :bronze_plan                       | 50
      :silver_plan                       | 50
      :premium_plan                      | 50
      :opensource_plan                   | 50
      :gold_plan                         | 150
      :ultimate_plan                     | 150
      :ultimate_trial_paid_customer_plan | 150
    end

    with_them do
      before do
        group.gitlab_subscription.update!(hosted_plan: create(plan))
      end

      it 'allows the plan cap of distinct emails per day', :aggregate_failures do
        expect(add_emails(daily_limit)).to all(be(true))
        expect(limiter.allow?('one-too-many@example.com')).to be(false)
      end
    end

    # early_adopter has no plan factory, so it's set the way GitlabSubscription's own spec does.
    it 'gives the legacy Early Adopter plan the Free cap', :aggregate_failures do
      early_adopter_uid = ::GitlabSubscriptions::SystemDefined::Plan.find_by(name: 'early_adopter').id
      group.gitlab_subscription.update!(hosted_plan_name_uid: early_adopter_uid)

      expect(project.root_namespace.actual_plan_name).to eq('early_adopter')
      expect(add_emails(20)).to all(be(true))
      expect(limiter.allow?('one-too-many@example.com')).to be(false)
    end

    it 'does not count an email again on the same day' do
      add_emails(18)

      expect(Array.new(5) { limiter.allow?('Repeat@example.com') }).to all(be(true))
      expect(limiter.allow?('last@example.com')).to be(true)
    end

    context 'when the cap is reached' do
      before do
        add_emails(20)
        limiter.allow?('refused@example.com')
      end

      it 'refuses new emails' do
        expect(limiter.allow?('new@example.com')).to be(false)
      end

      it 'keeps refusing an email it already refused' do
        expect(limiter.allow?('refused@example.com')).to be(false)
      end

      it 'still allows emails already counted today, in any case', :aggregate_failures do
        expect(limiter.allow?('user0@example.com')).to be(true)
        expect(limiter.allow?('USER19@example.com')).to be(true)
      end

      it 'still allows emails already counted today from another project in the top-level group' do
        subgroup_project = create(:project, group: create(:group, parent: group))

        expect(described_class.new(subgroup_project).allow?('user0@example.com')).to be(true)
      end
    end

    it 'treats emails that differ only in case as the same email' do
      add_emails(19)
      limiter.allow?('repeat@example.com')

      expect(limiter.allow?('REPEAT@example.com')).to be(true)
      expect(limiter.allow?('new@example.com')).to be(false)
    end

    it 'shares the cap across projects and subgroups of the top-level group' do
      subgroup_project = create(:project, group: create(:group, parent: group))

      add_emails(20, limiter: described_class.new(subgroup_project))

      expect(limiter.allow?('new@example.com')).to be(false)
    end

    it 'keeps separate caps for separate top-level groups' do
      other_project = create(:project, group: create(:group_with_plan, plan: :free_plan))

      add_emails(20, limiter: described_class.new(other_project))

      expect(limiter.allow?('new@example.com')).to be(true)
    end

    it 'does not keep email addresses in Redis' do
      limiter.allow?('private@example.com')

      keys = Gitlab::Redis::RateLimiting.with { |redis| redis.scan_each(match: '*').to_a }
      members = Gitlab::Redis::RateLimiting.with do |redis|
        keys.select { |key| redis.type(key) == 'set' }.flat_map { |key| redis.smembers(key) }
      end

      expect(members).to be_present
      expect(members.join(' ')).not_to include('@')
    end

    it 'logs each blocked email without the address' do
      add_emails(20)

      expect(Gitlab::AppJsonLogger).to receive(:warn).with(
        a_hash_including(
          Labkit::Fields::LOG_MESSAGE => 'Service Desk external participant limit reached',
          Labkit::Fields::CLASS_NAME => described_class.name,
          Labkit::Fields::GL_ROOT_NAMESPACE_ID => group.id,
          Labkit::Fields::GL_NAMESPACE_ID => project.namespace_id,
          Labkit::Fields::GL_PROJECT_ID => project.id,
          Labkit::Fields::ADDITIONAL_DETAILS => 'daily_limit: 20'
        )
      )

      limiter.allow?('blocked@example.com')
    end

    context 'when the feature flag is disabled' do
      before do
        stub_feature_flags(service_desk_external_participant_limit: false)
      end

      it 'allows every email without counting it' do
        expect(Gitlab::ApplicationRateLimiter).not_to receive(:throttled?)

        expect(add_emails(21)).to all(be(true))
      end
    end

    context 'when the feature flag is enabled only for another top-level group' do
      before do
        stub_feature_flags(service_desk_external_participant_limit: create(:group))
      end

      it 'allows every email' do
        expect(add_emails(21)).to all(be(true))
      end
    end

    context 'when on self-managed' do
      before do
        stub_saas_features(gitlab_com_subscriptions: false)
      end

      it 'allows every email without counting it' do
        expect(Gitlab::ApplicationRateLimiter).not_to receive(:throttled?)

        expect(add_emails(21)).to all(be(true))
      end
    end
  end
end
