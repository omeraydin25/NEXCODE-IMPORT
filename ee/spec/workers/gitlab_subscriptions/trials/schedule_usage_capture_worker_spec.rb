# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSubscriptions::Trials::ScheduleUsageCaptureWorker, :saas, :clean_gitlab_redis_queues,
  :clean_gitlab_redis_shared_state, feature_category: :acquisition do
  it_behaves_like 'worker with data consistency', described_class, data_consistency: :sticky

  it { is_expected.to include_module(CronjobQueue) }
  it { expect(described_class.get_feature_category).to eq(:acquisition) }

  describe '#perform' do
    let_it_be(:ultimate_trial_plan) { create(:ultimate_trial_plan) }

    let_it_be(:ending_soon) do
      create(:gitlab_subscription, :active_trial, hosted_plan: ultimate_trial_plan,
        namespace: create(:group), trial_ends_on: Date.current + 1)
    end

    let_it_be(:ending_later) do
      create(:gitlab_subscription, :active_trial, hosted_plan: ultimate_trial_plan,
        namespace: create(:group), trial_ends_on: Date.current + 10)
    end

    let_it_be(:captured_yesterday) do
      create(:gitlab_subscription, :active_trial, hosted_plan: ultimate_trial_plan,
        namespace: create(:group), trial_ends_on: Date.current + 2)
    end

    before_all do
      create(:gitlab_subscription_trial_usage, namespace: captured_yesterday.namespace,
        trial_starts_on: captured_yesterday.trial_starts_on, trial_ends_on: captured_yesterday.trial_ends_on)
    end

    before do
      allow_next_instance_of(Gitlab::SubscriptionPortal::SubscriptionUsageClient) do |client|
        allow(client).to receive(:get_trial_credits_used)
          .and_return({ success: true, creditsUsed: 3.0 })
      end
    end

    def scheduled_subscription_ids
      GitlabSubscriptions::Trials::CaptureUsageWorker.jobs.map { |job| job['args'] }
    end

    def scheduled_at_by_subscription_id
      GitlabSubscriptions::Trials::CaptureUsageWorker.jobs.to_h { |job| [job['args'].first, job['at'].to_i] }
    end

    it_behaves_like 'an idempotent worker' do
      it 'schedules capture for every trial ending inside the window' do
        scheduled = []
        allow(GitlabSubscriptions::Trials::CaptureUsageWorker)
          .to receive(:bulk_perform_in_with_contexts) { |_delay, subscriptions, **| scheduled.concat(subscriptions) }

        perform_idempotent_work

        expect(scheduled).to match_array([ending_soon, captured_yesterday] * 2)
      end
    end

    it 'enqueues one child job per trial ending inside the window, refreshing existing snapshots' do
      described_class.new.perform

      expect(scheduled_subscription_ids).to contain_exactly([ending_soon.id], [captured_yesterday.id])
    end

    it 'schedules one slice per interval, keeping a day\'s slice on the same tick', :freeze_time do
      also_ending_soon = create(:gitlab_subscription, :active_trial, hosted_plan: ultimate_trial_plan,
        namespace: create(:group), trial_ends_on: Date.current + 1)
      tick = described_class::SLICE_INTERVAL.to_i

      described_class.new.perform

      expect(scheduled_at_by_subscription_id).to eq(
        ending_soon.id => Time.current.to_i + tick,
        also_ending_soon.id => Time.current.to_i + tick,
        captured_yesterday.id => Time.current.to_i + (2 * tick)
      )
    end

    it 'starts a new slice once the current one is full', :freeze_time do
      stub_const("#{described_class}::SLICE_SIZE", 1)
      also_ending_soon = create(:gitlab_subscription, :active_trial, hosted_plan: ultimate_trial_plan,
        namespace: create(:group), trial_ends_on: Date.current + 1)
      tick = described_class::SLICE_INTERVAL.to_i

      described_class.new.perform

      expect(scheduled_at_by_subscription_id).to eq(
        ending_soon.id => Time.current.to_i + tick,
        also_ending_soon.id => Time.current.to_i + (2 * tick),
        captured_yesterday.id => Time.current.to_i + (3 * tick)
      )
    end

    it 'sets the namespace as the job context' do
      described_class.new.perform

      namespaces = GitlabSubscriptions::Trials::CaptureUsageWorker.jobs.map { |job| job['meta.root_namespace'] }

      expect(namespaces).to contain_exactly(ending_soon.namespace.full_path, captured_yesterday.namespace.full_path)
    end

    context 'when not on GitLab.com' do
      before do
        stub_saas_features(gitlab_com_subscriptions: false)
      end

      it 'schedules nothing' do
        described_class.new.perform

        expect(GitlabSubscriptions::Trials::CaptureUsageWorker.jobs).to be_empty
      end
    end
  end
end
