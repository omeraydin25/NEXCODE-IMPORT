# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSchema.types['ComplianceFramework'], feature_category: :compliance_management do
  include GraphqlHelpers

  subject { described_class }

  fields = %w[
    id
    name
    description
    updated_at
    color
    default
    namespace
    namespace_id
    pipeline_configuration_full_path
    projects
    approval_policies
    scan_result_policies
    scan_execution_policies
    pipeline_execution_policies
    pipeline_execution_schedule_policies
    compliance_requirements
    security_policies
    vulnerability_management_policies
    edit_path
  ]

  it 'has the correct fields' do
    is_expected.to have_graphql_fields(fields)
  end

  describe '#projects', :enable_admin_mode do
    let_it_be(:admin) { create(:admin) }
    let_it_be(:group) { create(:group) }
    let_it_be(:subgroup) { create(:group, parent: group) }
    let_it_be(:framework) { create(:compliance_framework, namespace: group) }
    let_it_be(:subgroup_project) { create(:project, group: subgroup) }
    let_it_be(:other_project) { create(:project) }

    subject(:projects) do
      resolve_field(:projects, framework, ctx: { compliance_framework_namespace: subgroup }, current_user: admin)
    end

    before_all do
      [subgroup_project, other_project].each do |project|
        create(:compliance_framework_project_setting, project: project, compliance_management_framework: framework)
      end
    end

    it 'uses the top-level group of the requested namespace as the feature flag actor' do
      stub_feature_flags(scope_compliance_framework_projects_to_namespace: group)

      expect(projects).to contain_exactly(subgroup_project)
    end

    it 'returns every assigned project when the feature flag is disabled for that top-level group' do
      stub_feature_flags(scope_compliance_framework_projects_to_namespace: create(:group))

      expect(projects).to contain_exactly(subgroup_project, other_project)
    end
  end
end
