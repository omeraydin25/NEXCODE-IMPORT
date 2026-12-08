# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ::Projects::ComplianceStandards::AdherencePolicy, feature_category: :compliance_management do
  let_it_be(:group) { create(:group) }
  let_it_be(:project) { create(:project, namespace: group) }
  let_it_be(:adherence) { create(:compliance_standards_adherence, project: project) }
  let_it_be(:group_owner) { create(:user, owner_of: group) }
  let_it_be(:project_owner) { create(:user, owner_of: project) }
  let_it_be(:non_member) { create(:user) }

  let(:project_level_report_available) { true }

  subject(:policy) { described_class.new(user, adherence) }

  describe 'read_compliance_adherence_report' do
    before do
      stub_licensed_features(
        group_level_compliance_adherence_report: true,
        project_level_compliance_adherence_report: project_level_report_available
      )
    end

    context 'when the user can read the report on the group only' do
      let(:user) { group_owner }
      let(:project_level_report_available) { false }

      it { expect_allowed(:read_compliance_adherence_report) }
    end

    context 'when the user can read the report on the project only' do
      let(:user) { project_owner }

      it { expect_allowed(:read_compliance_adherence_report) }
    end

    context 'when the user cannot read the report on the group or the project' do
      let(:user) { non_member }

      it { expect_disallowed(:read_compliance_adherence_report) }
    end
  end
end
