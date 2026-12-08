# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::DapFactory::AutoReview, feature_category: :dap_triggers do
  let_it_be_with_reload(:project) { create(:project, :in_group) }

  let(:available) { true }
  let(:decisions_available) { true }
  let(:availability) do
    instance_double(::Gitlab::Duo::CodeReview::Availability::Project).tap do |double|
      allow(double).to receive_messages(available?: available, decisions_settings_available?: decisions_available)
    end
  end

  subject(:auto_review) { described_class.new(project) }

  before do
    project.project_setting.update!(auto_duo_code_review_enabled: false, duo_code_review_decisions_enabled: false)
    allow(::Gitlab::Duo::CodeReview::Availability::Project).to receive(:new).with(project).and_return(availability)
  end

  it 'reports that automatic reviews are available but off' do
    expect(auto_review).to have_attributes(
      available?: true, enabled?: false, decisions_available?: true, decisions_enabled?: false,
      locked?: false, decisions_locked?: false
    )
  end

  describe '#decisions_available?' do
    it 'checks the decisions settings once' do
      auto_review.decisions_available?
      auto_review.decisions_enabled?

      expect(availability).to have_received(:decisions_settings_available?).once
    end
  end

  context 'when automatic reviews and decisions are on' do
    before do
      project.project_setting.update!(auto_duo_code_review_enabled: true, duo_code_review_decisions_enabled: true)
    end

    it { is_expected.to have_attributes(enabled?: true, decisions_enabled?: true) }

    context 'when decisions settings are not available' do
      let(:decisions_available) { false }

      it { is_expected.to have_attributes(decisions_available?: false, decisions_enabled?: false) }
    end
  end

  context 'when Duo Code Review is not available' do
    let(:available) { false }

    before do
      project.project_setting.update!(auto_duo_code_review_enabled: true)
    end

    it { is_expected.to have_attributes(available?: false, enabled?: false) }
  end

  context 'when the instance locks automatic reviews' do
    before do
      stub_application_setting(lock_auto_duo_code_review_enabled: true)
    end

    it { is_expected.to have_attributes(locked?: true, decisions_locked?: false) }
  end

  context 'when the instance locks decisions' do
    before do
      stub_application_setting(lock_duo_code_review_decisions_enabled: true)
    end

    it { is_expected.to have_attributes(locked?: false, decisions_locked?: true) }
  end

  it 'shares one availability object between automatic reviews and decisions' do
    auto_review.available?
    auto_review.decisions_enabled?

    expect(::Gitlab::Duo::CodeReview::Availability::Project).to have_received(:new).with(project).once
  end
end
