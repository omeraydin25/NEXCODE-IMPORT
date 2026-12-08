# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Trial first-steps checklist', :js, :saas, feature_category: :activation do
  let_it_be(:user) { create(:user) }
  let_it_be(:group) { create(:group, owners: user) }

  before do
    # The presenter only shows the card for an active trial.
    create(:gitlab_subscription, :ultimate_trial, :active_trial, namespace: group)

    stub_experiments(trial_first_steps_checklist: { variant: variant, assigned: true })

    # Enrol through the real trial apply hook, so assignment comes from there and not the page.
    allow_next_instance_of(GitlabSubscriptions::Trials::ApplyTrialService) do |service|
      allow(service).to receive(:execute).and_return(ServiceResponse.success)
    end
    GitlabSubscriptions::Trials::ApplyTrialWorker.new.perform(user.id, { 'namespace_id' => group.id })

    sign_in(user)
    visit group_path(group)
  end

  # Each arm defines walk_journey (before the contract is asserted) and check_after_journey.
  shared_examples 'trial first-steps checklist journey' do
    it 'emits every event the journey declares for its variant', :capture_snowplow_events do
      walk_journey

      expect_snowplow_tracking_journey('trial_first_steps_checklist', variant: variant)

      check_after_journey
    end
  end

  context 'when the group is assigned to candidate' do
    let(:variant) { :candidate }

    it_behaves_like 'trial first-steps checklist journey' do
      def walk_journey
        expect(page).to have_testid('trial-first-steps-checklist')
        expect(page.evaluate_script('window.gl.experiments.trial_first_steps_checklist'))
          .to include('experiment' => 'trial_first_steps_checklist', 'variant' => 'candidate')

        find_by_testid('trial-first-steps-checklist-close').click

        expect(page).to have_no_testid('trial-first-steps-checklist')

        # The dismissal must be saved, so sessionStorage alone cannot hide the card on reload.
        wait_for('dismissal callout saved') do
          Users::GroupCallout.exists?(user: user, group: group, feature_name: 'trial_first_steps_checklist')
        end
      end

      def check_after_journey
        page.refresh

        expect(page).to have_testid('group-page-sidebar')
        expect(page).to have_no_testid('trial-first-steps-checklist')
      end
    end
  end

  context 'when the group is assigned to control' do
    let(:variant) { :control }

    it_behaves_like 'trial first-steps checklist journey' do
      def walk_journey
        expect(page).to have_testid('group-page-sidebar')
        expect(page).to have_no_testid('trial-first-steps-checklist')
      end

      def check_after_journey
        # The browser's page view is sent on page init, so its card events would have arrived too.
        wait_for_snowplow_event(event_type: 'pv', platform: 'web')

        expect(find_snowplow_event(action: 'render_checklist')).to be_nil
        expect(find_snowplow_event(action: 'dismiss_checklist')).to be_nil
      end
    end
  end
end
