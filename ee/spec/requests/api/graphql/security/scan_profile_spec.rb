# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Querying a security scan profile', feature_category: :security_testing_configuration do
  include GraphqlHelpers

  let_it_be(:group) { create(:group) }
  let_it_be(:user) { create(:user, developer_of: group) }
  let_it_be(:scan_profile) { create(:security_scan_profile, namespace: group, scan_type: :sast, name: 'Custom SAST') }

  let(:profile_id) { scan_profile.to_global_id.to_s }
  let(:boundary) { ::Authz::Boundary.for(group) }

  let(:query) do
    graphql_query_for(:security_scan_profile, { id: profile_id }, 'id name')
  end

  let(:pat) do
    create(:granular_pat, user: user, boundary: boundary,
      permissions: permissions.map do |permission|
        ::Authz::PermissionGroups::Assignable.preferred_for_permission(permission).name
      end)
  end

  before do
    stub_licensed_features(security_scan_profiles: true)
    post_graphql(query, token: { personal_access_token: pat })
  end

  context 'with a granular token that holds read_security_scan_profiles on the group' do
    let(:permissions) { [:read_security_scan_profiles] }

    it 'returns the scan profile', :aggregate_failures do
      expect_graphql_errors_to_be_empty
      expect(graphql_data_at(:security_scan_profile, :id)).to eq(scan_profile.to_global_id.to_s)
    end
  end

  context 'with a granular token that holds only read_group on the group' do
    let(:permissions) { [:read_group] }

    it 'does not return the scan profile', :aggregate_failures do
      expect(json_response['data']).to be_nil
      expect(graphql_errors.pluck('path')).to contain_exactly(['securityScanProfile'])
    end
  end

  # A GitLab default preset is resolved unpersisted and has no namespace, so the
  # instance is its boundary.
  context 'when the ID names a GitLab default preset' do
    let(:preset) { ::Security::DefaultScanProfiles.find_by_preset_key('triage_and_remediation_standard') }
    let(:profile_id) { "gid://gitlab/Security::ScanProfile/#{preset.preset_key}" }
    let(:permissions) { [:read_security_scan_profiles] }

    context 'with a granular token that holds read_security_scan_profiles on the instance' do
      let(:boundary) { ::Authz::Boundary.for(:instance) }

      it 'returns the preset', :aggregate_failures do
        expect_graphql_errors_to_be_empty
        expect(graphql_data_at(:security_scan_profile, :name)).to eq(preset.name)
      end
    end

    context 'with a granular token that holds read_security_scan_profiles only on the group' do
      it 'does not return the preset', :aggregate_failures do
        expect(json_response['data']).to be_nil
        expect(graphql_errors.pluck('path')).to contain_exactly(['securityScanProfile'])
      end
    end
  end
end
