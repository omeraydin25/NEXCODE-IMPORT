# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::DuoWorkflows::WorkflowActivityEvent, feature_category: :duo_agent_platform do
  subject(:workflow_activity_event) { build(:duo_workflows_workflow_activity_event) }

  it_behaves_like 'a duo workflow link model with project_xor_namespace validation' do
    let(:link_model) { workflow_activity_event }
  end

  it { is_expected.to belong_to(:workflow) }
  it { is_expected.to belong_to(:event).class_name('::Event') }
  it { is_expected.to belong_to(:project) }
  it { is_expected.to belong_to(:namespace) }

  it { is_expected.to validate_presence_of(:workflow) }
  it { is_expected.to validate_presence_of(:event) }
  it { is_expected.to validate_presence_of(:link_type) }

  it 'defines the link_type enum' do
    is_expected.to define_enum_for(:link_type)
      .with_values(created: 1)
      .with_prefix(:link_type)
  end

  describe 'uniqueness' do
    it 'is enforced per workflow, event, and link type by the database' do
      existing = create(:duo_workflows_workflow_activity_event)

      duplicate = build(:duo_workflows_workflow_activity_event,
        workflow: existing.workflow, event: existing.event, link_type: existing.link_type)

      expect { duplicate.save!(validate: false) }.to raise_error(ActiveRecord::RecordNotUnique)
    end
  end

  describe '.ensure_link' do
    let_it_be(:project) { create(:project) }
    let_it_be(:workflow) { create(:duo_workflows_workflow, project: project) }
    let_it_be(:event) { create(:event, :closed, project: project) }

    let(:artifact) { event }
    let(:link_type) { :created }
    let(:artifact_attr) { :event }

    it_behaves_like 'a duo workflow link model with ensure_link'
  end
end
