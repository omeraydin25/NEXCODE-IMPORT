# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ::ComplianceManagement::Projects::ComplianceViolationPolicy, feature_category: :compliance_management do
  let_it_be(:group) { create(:group) }
  let_it_be(:project) { create(:project, namespace: group) }
  let_it_be(:group_owner) { create(:user, owner_of: group) }
  let_it_be(:project_owner) { create(:user, owner_of: project) }
  let_it_be(:framework) { create(:compliance_framework, namespace: group) }
  let_it_be(:requirement) { create(:compliance_requirement, namespace: group, framework: framework) }
  let_it_be(:control) { create(:compliance_requirements_control, compliance_requirement: requirement) }
  let_it_be(:audit_event) { create(:audit_events_project_audit_event, project_id: project.id) }

  let_it_be(:violation) do
    create(:project_compliance_violation, namespace: group, project: project,
      audit_event_id: audit_event.id,
      audit_event_table_name: :project_audit_events,
      compliance_control: control,
      status: 0
    )
  end

  let(:abilities) { %i[read_compliance_violations_report update_compliance_violations_report create_note] }
  let(:group_licensed) { false }
  let(:project_licensed) { false }

  subject(:policy) { described_class.new(current_user, violation) }

  before do
    stub_licensed_features(
      group_level_compliance_violations_report: group_licensed,
      project_level_compliance_violations_report: project_licensed
    )
  end

  context 'when the user has access through the group only' do
    let(:current_user) { group_owner }
    let(:group_licensed) { true }

    it { expect_allowed(*abilities) }
  end

  context 'when the user has access through the project only' do
    let(:current_user) { project_owner }
    let(:project_licensed) { true }

    it { expect_allowed(*abilities) }
  end

  context 'when neither the group nor the project report is licensed' do
    let(:current_user) { group_owner }

    it { expect_disallowed(*abilities) }
  end

  context 'when the user can read the project report but not update it' do
    let(:current_user) { create(:user, :auditor) }
    let(:project_licensed) { true }

    it 'only allows reading the report', :aggregate_failures do
      expect_allowed(:read_compliance_violations_report)
      expect_disallowed(:update_compliance_violations_report, :create_note)
    end
  end
end
