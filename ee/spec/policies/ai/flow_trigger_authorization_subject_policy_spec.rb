# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::FlowTriggerAuthorizationSubjectPolicy, feature_category: :dap_triggers do
  include Ai::Catalog::TestHelpers

  let_it_be(:group) { create(:group) }
  let_it_be(:project) { create(:project, :private, group: create(:group, parent: group)) }
  let_it_be(:sibling_project) { create(:project, :private, group: group) }
  let_it_be(:project_outside_group) { create(:project, :private) }

  let_it_be(:reporter) { create(:user, reporter_of: project) }
  let_it_be(:developer) { create(:user, developer_of: [project, project_outside_group]) }
  let_it_be(:group_maintainer) { create(:user, maintainer_of: group) }

  let_it_be_with_refind(:group_trigger) { create(:ai_flow_trigger, :for_inheritance_consumer, group: group) }

  let(:current_user) { developer }
  let(:scoped_project) { project }
  let(:trigger) { group_trigger }

  subject(:policy) do
    described_class.new(current_user, Ai::FlowTriggerAuthorizationSubject.new(trigger, scoped_project))
  end

  before do
    enable_ai_catalog
    allow(::Gitlab::Llm::StageCheck).to receive(:available?).and_return(true)
    [reporter, developer, group_maintainer].each do |user|
      allow(user).to receive_messages(allowed_to_use?: true, allowed_to_use_through_namespace?: true)
    end
  end

  context 'when the user is a project developer who is not a group member' do
    it { expect_allowed(:read_ai_flow_trigger) }
  end

  context 'when the user can read the trigger on the top-level group' do
    let(:current_user) { group_maintainer }
    let(:scoped_project) { project_outside_group }

    it { expect_allowed(:read_ai_flow_trigger) }
  end

  context 'when the user is a project reporter' do
    let(:current_user) { reporter }

    it { expect_disallowed(:read_ai_flow_trigger) }
  end

  context 'when the user is anonymous and the project is public' do
    let_it_be(:public_project) { create(:project, :public, group: group) }

    let(:current_user) { nil }
    let(:scoped_project) { public_project }

    it { expect_disallowed(:read_ai_flow_trigger) }
  end

  context 'when the user is a developer of another project in the group only' do
    let(:scoped_project) { sibling_project }

    it { expect_disallowed(:read_ai_flow_trigger) }
  end

  context 'when the project is outside the group of the trigger' do
    let(:scoped_project) { project_outside_group }

    it { expect_disallowed(:read_ai_flow_trigger) }
  end

  context 'when ai_catalog_group_inherited_consumers feature flag is disabled' do
    before do
      stub_feature_flags(ai_catalog_group_inherited_consumers: false)
    end

    it { expect_disallowed(:read_ai_flow_trigger) }
  end

  context 'when the inheritance record cannot be read' do
    before do
      NamespaceSetting.find_by(namespace_id: group.id).update!(duo_custom_flows_enabled: false)
    end

    it { expect_disallowed(:read_ai_flow_trigger) }
  end
end
