# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Gitlab Organization Data Isolation', feature_category: :organization do
  let_it_be(:isolated_organization) { create(:organization, :isolated) }
  let_it_be(:other_organization) { create(:organization) }

  before do
    stub_current_data_context(organization: isolated_organization)
  end

  # The Sec database has no projects or namespaces tables, so tables sharded by
  # project_id or namespace_id are scoped through the Sec mirror tables. All
  # tables share one database here, so only the SQL assertions prove that.
  context 'when the table is on the Sec database' do
    context 'when sharded by project_id' do
      let_it_be(:project_isolated) { create(:project, organization: isolated_organization) }
      let_it_be(:project_other) { create(:project, organization: other_organization) }
      let_it_be(:exclusion_isolated) { create(:project_security_exclusion, :with_raw_value, project: project_isolated) }
      let_it_be(:exclusion_other) { create(:project_security_exclusion, :with_raw_value, project: project_other) }

      # Stands in for ::Projects::ProcessSyncEventsWorker, which specs do not run
      let_it_be(:mirror_isolated) { create(:security_project_mirror, project: project_isolated) }
      let_it_be(:mirror_other) { create(:security_project_mirror, project: project_other) }

      it 'scopes through sec_project_mirrors' do
        sql = Security::ProjectSecurityExclusion.all.to_sql

        expect(sql).to include('FROM "sec_project_mirrors"')
        expect(sql).not_to include('FROM "projects"')
        expect(Security::ProjectSecurityExclusion.all).to contain_exactly(exclusion_isolated)
      end
    end

    context 'when sharded by namespace_id' do
      let_it_be(:group_isolated) { create(:group, organization: isolated_organization) }
      let_it_be(:group_other) { create(:group, organization: other_organization) }
      let_it_be(:exclusion_isolated) { create(:group_security_exclusion, group: group_isolated) }
      let_it_be(:exclusion_other) { create(:group_security_exclusion, group: group_other) }

      # Stands in for ::Namespaces::ProcessSyncEventsWorker, which specs do not run
      let_it_be(:mirror_isolated) { create(:security_namespace_mirror, namespace: group_isolated) }
      let_it_be(:mirror_other) { create(:security_namespace_mirror, namespace: group_other) }

      it 'scopes through sec_namespace_mirrors' do
        sql = Security::GroupSecurityExclusion.all.to_sql

        expect(sql).to include('FROM "sec_namespace_mirrors"')
        expect(sql).not_to include('FROM "namespaces"')
        expect(Security::GroupSecurityExclusion.all).to contain_exactly(exclusion_isolated)
      end
    end
  end
end
