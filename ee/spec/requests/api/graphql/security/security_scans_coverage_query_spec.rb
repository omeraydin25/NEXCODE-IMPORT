# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Security scan coverage queries with an ai_workflows token', feature_category: :security_asset_inventories do
  include GraphqlHelpers

  let_it_be(:user) { create(:user) }
  let_it_be(:group) { create(:group, developers: [user]) }
  let_it_be(:project) { create(:project, group: group) }
  let_it_be(:oauth_access_token) { create(:oauth_access_token, user: user, scopes: [:ai_workflows]) }

  let_it_be(:project_status) do
    create(:analyzer_project_status, :secret_detection_pipeline_based, project: project, status: :success)
  end

  let_it_be(:namespace_status) do
    create(:analyzer_namespace_status, namespace: group, analyzer_type: :secret_detection_pipeline_based, success: 1)
  end

  let(:profile_fields) do
    'availableSecurityScanProfiles { id name description scanType gitlabRecommended projectCount }'
  end

  let(:group_query) do
    <<~GRAPHQL
      query SecurityScansGroupCoverage($fullPath: ID!) {
        group(fullPath: $fullPath) {
          id
          fullPath
          analyzerStatuses { analyzerType success failure stale notConfigured totalProjectsCount updatedAt }
          #{profile_fields}
        }
      }
    GRAPHQL
  end

  let(:project_query) do
    <<~GRAPHQL
      query SecurityScansProjectCoverage($fullPath: ID!, $rootGroupPath: ID!) {
        project(fullPath: $fullPath) {
          id
          fullPath
          analyzerStatuses { analyzerType status source lastCall }
        }
        group(fullPath: $rootGroupPath) {
          id
          #{profile_fields}
        }
      }
    GRAPHQL
  end

  before do
    stub_licensed_features(security_inventory: true, security_scan_profiles: true)
  end

  it 'returns the group coverage and available profiles', :aggregate_failures do
    post_graphql(group_query, variables: { fullPath: group.full_path }, token: { oauth_access_token: })

    expect(graphql_errors).to be_nil
    expect(graphql_data_at(:group, :full_path)).to eq(group.full_path)
    expect(graphql_data_at(:group, :analyzer_statuses)).to include(
      a_hash_including('analyzerType' => 'SECRET_DETECTION_PIPELINE_BASED', 'success' => 1, 'totalProjectsCount' => 1)
    )
    expect(graphql_data_at(:group, :available_security_scan_profiles).pluck('id'))
      .to include('gid://gitlab/Security::ScanProfile/sast')
  end

  it 'returns the project coverage and root group profiles', :aggregate_failures do
    post_graphql(
      project_query,
      variables: { fullPath: project.full_path, rootGroupPath: group.full_path },
      token: { oauth_access_token: }
    )

    expect(graphql_errors).to be_nil
    expect(graphql_data_at(:project, :analyzer_statuses)).to contain_exactly(
      a_hash_including('analyzerType' => 'SECRET_DETECTION_PIPELINE_BASED', 'status' => 'SUCCESS')
    )
    expect(graphql_data_at(:group, :available_security_scan_profiles).pluck('id'))
      .to include('gid://gitlab/Security::ScanProfile/sast')
  end
end
