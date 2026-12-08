# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSubscriptions::Trials::FirstStepsChecklistPresenter, :saas, :experiment,
  feature_category: :activation do
  # rubocop:disable RSpec/FactoryBot/AvoidCreate -- the presenter reads persisted trial, membership and callout records
  let_it_be_with_refind(:owner) { create(:user) }
  let_it_be(:group) do
    create(
      :group_with_plan,
      plan: :ultimate_trial_plan,
      trial: true,
      trial_starts_on: Date.current,
      trial_ends_on: 30.days.from_now,
      owners: owner
    )
  end

  let(:user) { owner }
  let(:namespace) { group }

  subject(:presenter) { described_class.new(namespace, user: user) }

  # The spec suite disables the experiment cache; these contexts need a real one.
  shared_context 'with the experiment cache' do
    before do
      allow(Gitlab::Experiment::Configuration).to receive(:cache).and_call_original
      experiment(:trial_first_steps_checklist, namespace: namespace).cache.delete
    end
  end

  shared_examples 'no card' do
    it 'does not show the card or publish the experiment' do
      expect(presenter.show_card?).to be(false)
      expect(ApplicationExperiment.published_experiments).not_to have_key('trial_first_steps_checklist')
    end
  end

  context 'when the group is assigned to candidate' do
    before do
      stub_experiments(trial_first_steps_checklist: { variant: :candidate, assigned: true })
    end

    it 'shows the card' do
      expect(presenter.show_card?).to be(true)
    end

    it 'publishes the assignment for the frontend' do
      presenter.show_card?

      expect(ApplicationExperiment.published_experiments['trial_first_steps_checklist']).to include(
        experiment: 'trial_first_steps_checklist', excluded: false, variant: 'candidate'
      )
    end

    context 'when the user dismissed the card' do
      before do
        create(:group_callout, user: user, group: group, feature_name: :trial_first_steps_checklist)
      end

      it_behaves_like 'no card'
    end

    context 'when the group is a subgroup' do
      let_it_be(:subgroup) { create(:group, parent: group) }

      let(:namespace) { subgroup }

      it_behaves_like 'no card'
    end

    context 'when the group has no trial' do
      let_it_be(:free_group) { create(:group, owners: owner) }

      let(:namespace) { free_group }

      it_behaves_like 'no card'
    end

    context 'when the trial has ended' do
      let_it_be(:expired_group) do
        create(
          :group_with_plan,
          plan: :ultimate_trial_plan,
          trial: true,
          trial_starts_on: 31.days.ago,
          trial_ends_on: 1.day.ago,
          owners: owner
        )
      end

      let(:namespace) { expired_group }

      it_behaves_like 'no card'
    end

    context 'when the group is on a paid plan without an active trial' do
      let_it_be(:paid_group) { create(:group_with_plan, plan: :ultimate_plan, owners: owner) }

      let(:namespace) { paid_group }

      it_behaves_like 'no card'
    end

    context 'when the user is a maintainer' do
      let_it_be(:maintainer) { create(:user, maintainer_of: group) }

      let(:user) { maintainer }

      it_behaves_like 'no card'
    end

    context 'when there is no user' do
      let(:user) { nil }

      it_behaves_like 'no card'
    end
  end

  context 'when the group is assigned to control' do
    before do
      stub_experiments(trial_first_steps_checklist: { variant: :control, assigned: true })
    end

    it 'does not show the card' do
      expect(presenter.show_card?).to be(false)
    end

    it 'publishes the control assignment for the frontend' do
      presenter.show_card?

      expect(ApplicationExperiment.published_experiments['trial_first_steps_checklist']).to include(
        experiment: 'trial_first_steps_checklist', excluded: false, variant: 'control'
      )
    end
  end

  context 'when the group was never assigned', :clean_gitlab_redis_shared_state do
    include_context 'with the experiment cache'

    before do
      stub_feature_flags(trial_first_steps_checklist: true)
    end

    it 'does not show the card' do
      expect(presenter.show_card?).to be(false)
    end

    it 'does not assign the group on page load' do
      presenter.show_card?

      expect_no_snowplow_event(
        category: 'trial_first_steps_checklist', action: :assignment, namespace: anything, context: anything
      )
      expect(experiment(:trial_first_steps_checklist, namespace: group).cache.read).to be_nil
      # The layout leaves excluded experiments out of window.gl.experiments.
      expect(ApplicationExperiment.published_experiments['trial_first_steps_checklist']).to include(excluded: true)
    end
  end

  context 'with a real cached assignment', :clean_gitlab_redis_shared_state do
    include_context 'with the experiment cache'

    before do
      stub_feature_flags(trial_first_steps_checklist: true)
    end

    context 'when the group is cached as candidate' do
      before do
        experiment(:trial_first_steps_checklist, namespace: group).run(:candidate)
      end

      it 'shows the card' do
        expect(presenter.show_card?).to be(true)
      end
    end

    context 'when the group is cached as control' do
      before do
        experiment(:trial_first_steps_checklist, namespace: group).run(:control)
      end

      it 'does not show the card' do
        expect(presenter.show_card?).to be(false)
      end
    end
  end

  describe '#attributes' do
    it 'returns the mount point data' do
      expect(presenter.attributes).to eq(groupId: group.id, dismissFeatureName: 'trial_first_steps_checklist')
    end
  end
  # rubocop:enable RSpec/FactoryBot/AvoidCreate
end
