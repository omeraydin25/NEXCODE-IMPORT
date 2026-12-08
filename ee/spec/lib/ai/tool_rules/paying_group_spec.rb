# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::ToolRules::PayingGroup, :saas_gitlab_com_subscriptions, feature_category: :ai_agents do
  let_it_be(:user) { create(:user) }
  let_it_be(:project_group) { create(:group) }
  let_it_be(:project) { create(:project, namespace: create(:group, parent: project_group)) }
  let_it_be(:paying) { create(:group) }

  let(:governing_namespace) { paying }

  subject(:paying_group) { described_class.for(user: user, container: project) }

  before do
    allow(::Ai::UserAuthorizer).to receive(:for).with(user)
      .and_return(instance_double(::Ai::UserAuthorizer, governing_namespace: governing_namespace))
  end

  it 'returns the group paying for the user in a project outside it' do
    expect(paying_group).to eq(paying)
  end

  it 'asks for the governing namespace of the container' do
    paying_group

    expect(::Ai::UserAuthorizer.for(user)).to have_received(:governing_namespace).with(project)
  end

  context 'when the user is paid for by the project\'s own top-level group' do
    let(:governing_namespace) { project_group }

    it { is_expected.to be_nil }
  end

  context 'when the user has no governing namespace' do
    let(:governing_namespace) { nil }

    it { is_expected.to be_nil }
  end

  context 'when the governing namespace is not a group' do
    let(:governing_namespace) { user.namespace }

    it { is_expected.to be_nil }
  end

  context 'when the flag is off for the paying group' do
    before do
      stub_feature_flags(duo_tool_governance_paying_group: project_group)
    end

    it { is_expected.to be_nil }
  end

  context 'when the flag is off for every group' do
    before do
      stub_feature_flags(duo_tool_governance_paying_group: false)
    end

    it 'returns nil without looking up the governing namespace' do
      expect(paying_group).to be_nil
      expect(::Ai::UserAuthorizer).not_to have_received(:for)
    end
  end

  context 'without a user or container' do
    it 'returns nil', :aggregate_failures do
      expect(described_class.for(user: nil, container: project)).to be_nil
      expect(described_class.for(user: user, container: nil)).to be_nil
    end
  end

  context 'when not on GitLab.com' do
    before do
      stub_saas_features(gitlab_com_subscriptions: false)
    end

    it { is_expected.to be_nil }
  end
end
