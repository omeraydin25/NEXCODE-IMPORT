# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Duo::CodeReview, feature_category: :dap_code_review do
  let_it_be(:group) { build_stubbed(:group) }
  let_it_be(:project) { build_stubbed(:project, group: group) }
  let_it_be(:merge_request) { build_stubbed(:merge_request, source_project: project) }
  let_it_be(:user) { build_stubbed(:user, developer_of: project) }

  describe '.enabled?' do
    let(:active_mode) { instance_double(Gitlab::Duo::CodeReview::Modes::Base, enabled?: double) }

    shared_examples 'delegates to ModeResolver.enabled?' do
      it 'delegates to ModeResolver.enabled?' do
        stub_active_mode_with(active_mode)

        expect(active_mode).to receive(:enabled?)

        described_class.enabled?(user: user, container: container)
      end
    end

    context 'when container is a group' do
      let(:container) { group }

      include_examples 'delegates to ModeResolver.enabled?'
    end

    context 'when container is a project' do
      let(:container) { project }

      include_examples 'delegates to ModeResolver.enabled?'
    end
  end

  describe '.allowed_for_merge_request?' do
    subject(:allowed) { described_class.allowed_for_merge_request?(user: user, merge_request: merge_request) }

    let(:enabled) { true }
    let(:can_create_note) { true }

    before do
      allow(described_class).to receive(:enabled?).with(user: user, container: project).and_return(enabled)
      allow(Ability).to receive(:allowed?).with(user, :create_note, merge_request).and_return(can_create_note)
    end

    it { is_expected.to be(true) }

    context 'when Duo Code Review is not enabled for the project' do
      let(:enabled) { false }

      it { is_expected.to be(false) }
    end

    context 'when the user cannot comment on the merge request' do
      let(:can_create_note) { false }

      it { is_expected.to be(false) }
    end

    context 'with the real create_note check' do
      let_it_be(:private_project) { create(:project, :private) }
      let_it_be(:merge_request) { create(:merge_request, source_project: private_project) }
      let_it_be(:developer) { create(:user, developer_of: private_project) }
      let_it_be(:guest) { create(:user, guest_of: private_project) }

      before do
        allow(described_class).to receive(:enabled?).and_return(true)
        allow(Ability).to receive(:allowed?).and_call_original
      end

      context 'when the user is a developer' do
        let(:user) { developer }

        it { is_expected.to be(true) }
      end

      context 'when the user is a guest who cannot comment' do
        let(:user) { guest }

        it { is_expected.to be(false) }
      end
    end
  end

  describe '.mode' do
    let(:active_mode) { instance_double(Gitlab::Duo::CodeReview::Modes::Base, mode: double) }

    shared_examples 'delegates to ModeResolver.mode' do
      it 'delegates to ModeResolver.mode' do
        stub_active_mode_with(active_mode)

        expect(active_mode).to receive(:mode)

        described_class.mode(user: user, container: container)
      end
    end

    context 'when container is a group' do
      let(:container) { group }

      include_examples 'delegates to ModeResolver.mode'
    end

    context 'when container is a project' do
      let(:container) { project }

      include_examples 'delegates to ModeResolver.mode'
    end
  end

  describe '.dap?' do
    subject(:dap) { described_class.dap?(user: user, container: project) }

    before do
      stub_active_mode_with(active_mode)
    end

    context 'when active mode is dap' do
      let(:active_mode) { instance_double(Gitlab::Duo::CodeReview::Modes::Dap, mode: :dap) }

      it { is_expected.to be(true) }
    end

    context 'when active mode is classic' do
      let(:active_mode) { instance_double(Gitlab::Duo::CodeReview::Modes::Classic, mode: :classic) }

      it { is_expected.to be(false) }
    end

    context 'when active mode is disabled' do
      let(:active_mode) { instance_double(Gitlab::Duo::CodeReview::Modes::Disabled, mode: :disabled) }

      it { is_expected.to be(false) }
    end
  end

  describe '.level_for' do
    using RSpec::Parameterized::TableSyntax

    subject { described_class.level_for(build(:duo_workflows_workflow, flow_metadata_json: flow_metadata_json)) }

    where(:flow_metadata_json, :level) do
      { flow_id: 'code_review' }.to_json          | :lite
      { flow_id: 'standard_code_review' }.to_json | :standard
      { flow_id: 'developer' }.to_json            | nil
      '"standard_code_review"'                    | nil
      nil                                         | nil
    end

    with_them do
      it { is_expected.to eq(level) }
    end
  end

  private

  def stub_active_mode_with(active_mode)
    allow(Gitlab::Duo::CodeReview::ModeResolver)
      .to receive(:new)
      .and_return(active_mode)
  end

  describe '.standard_available?' do
    subject(:available) { described_class.standard_available?(project: container) }

    let(:container) { project }

    before do
      stub_feature_flags(duo_code_review_standard_flow: group)
      allow(group).to receive(:duo_beta_flows_enabled?).and_return(true)
      allow(project).to receive(:duo_code_review_depth_allowed).and_return(true)
    end

    it { is_expected.to be(true) }

    context 'when the flag is disabled for the root group' do
      before do
        stub_feature_flags(duo_code_review_standard_flow: false)
      end

      it { is_expected.to be(false) }
    end

    context 'when beta flows are disabled for the root group' do
      before do
        allow(group).to receive(:duo_beta_flows_enabled?).and_return(false)
      end

      it { is_expected.to be(false) }
    end

    context 'when the project does not allow standard reviews' do
      before do
        allow(project).to receive(:duo_code_review_depth_allowed).and_return(false)
      end

      it { is_expected.to be(false) }
    end

    context 'when there is no project' do
      let(:container) { nil }

      it { is_expected.to be(false) }
    end
  end

  describe '.standard_unavailable_reason' do
    using RSpec::Parameterized::TableSyntax

    subject(:reason) { described_class.standard_unavailable_reason(project: project) }

    where(:flag_actor, :beta_flows_enabled, :depth_allowed, :expected_reason) do
      ref(:group) | true  | true  | nil
      false       | true  | true  | :feature_disabled
      ref(:group) | false | true  | :beta_flows_disabled
      ref(:group) | true  | false | :depth_not_allowed
      false       | false | false | :feature_disabled
      ref(:group) | false | false | :beta_flows_disabled
    end

    with_them do
      before do
        stub_feature_flags(duo_code_review_standard_flow: flag_actor)
        allow(group).to receive(:duo_beta_flows_enabled?).and_return(beta_flows_enabled)
        allow(project).to receive(:duo_code_review_depth_allowed).and_return(depth_allowed)
      end

      it { is_expected.to eq(expected_reason) }
    end

    context 'when there is no project' do
      it 'names the missing project' do
        expect(described_class.standard_unavailable_reason(project: nil)).to eq(:no_project)
      end
    end
  end
end
