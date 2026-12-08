# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Querying a scan profile project count scoped to a namespace',
  feature_category: :security_testing_configuration do
  include GraphqlHelpers

  let_it_be(:root_group) { create(:group) }
  let_it_be(:subgroup) { create(:group, parent: root_group) }
  let_it_be(:nested_subgroup) { create(:group, parent: subgroup) }
  let_it_be(:user) { create(:user) }

  let_it_be(:scan_profile) do
    create(:security_scan_profile, namespace: root_group, scan_type: :sast, name: 'SAST Profile')
  end

  let_it_be(:root_project) { create(:project, group: root_group) }
  let_it_be(:subgroup_project) { create(:project, group: subgroup) }
  let_it_be(:nested_project) { create(:project, group: nested_subgroup) }

  let(:queried_group) { subgroup }

  let(:query) do
    graphql_query_for(
      :group,
      { full_path: queried_group.full_path },
      query_graphql_field(
        :available_security_scan_profiles,
        { type: :SAST },
        'name projectCount projectCountInNamespace'
      )
    )
  end

  def returned_profile
    graphql_data_at(:group, :available_security_scan_profiles)&.find { |profile| profile['name'] == 'SAST Profile' }
  end

  before_all do
    root_group.add_developer(user)

    create(:security_scan_profile_project, scan_profile: scan_profile, project: root_project)
    create(:security_scan_profile_project, scan_profile: scan_profile, project: subgroup_project)
    create(:security_scan_profile_project, scan_profile: scan_profile, project: nested_project)
  end

  before do
    stub_licensed_features(security_scan_profiles: true)
  end

  context 'when the feature flag is enabled' do
    it 'counts the queried subtree and leaves the root-wide count unchanged', :aggregate_failures do
      post_graphql(query, current_user: user)

      counts = graphql_data_at(:group, :available_security_scan_profiles)
        .to_h { |profile| [profile['name'], profile['projectCountInNamespace']] }

      expect(counts).to eq('SAST Profile' => 2, 'SAST (default)' => 0)
      expect(returned_profile['projectCount']).to eq(3)
    end

    context 'when two groups are queried in one request' do
      let(:query) do
        <<~GRAPHQL
          query {
            subgroup: group(fullPath: "#{subgroup.full_path}") {
              availableSecurityScanProfiles(type: SAST) { name projectCountInNamespace }
            }
            nested: group(fullPath: "#{nested_subgroup.full_path}") {
              availableSecurityScanProfiles(type: SAST) { name projectCountInNamespace }
            }
          }
        GRAPHQL
      end

      it 'counts each group separately', :aggregate_failures do
        post_graphql(query, current_user: user)

        count_for = ->(group_alias) do
          graphql_data_at(group_alias, :available_security_scan_profiles)
            .find { |profile| profile['name'] == 'SAST Profile' }['projectCountInNamespace']
        end

        expect(count_for.call(:subgroup)).to eq(2)
        expect(count_for.call(:nested)).to eq(1)
      end
    end

    context 'when the deepest subgroup is queried' do
      let(:queried_group) { nested_subgroup }

      it 'counts only that subtree' do
        post_graphql(query, current_user: user)

        expect(returned_profile['projectCountInNamespace']).to eq(1)
      end
    end

    context 'when the root group is queried' do
      let(:queried_group) { root_group }

      it 'agrees with the root-wide count' do
        post_graphql(query, current_user: user)

        expect(returned_profile['projectCountInNamespace']).to eq(returned_profile['projectCount'])
      end
    end

    # Warmed first so both measurements run against the same cached licence and
    # feature-flag state, leaving the profile count as the only difference between them.
    it 'does not issue a query per scan profile' do
      post_graphql(query, current_user: user)

      control = ActiveRecord::QueryRecorder.new do
        post_graphql(query, current_user: user)
      end

      other_profile = create(:security_scan_profile, namespace: root_group, scan_type: :sast, name: 'Second Profile')
      create(:security_scan_profile_project, scan_profile: other_profile, project: subgroup_project)

      expect do
        post_graphql(query, current_user: user)
      end.not_to exceed_query_limit(control)
    end
  end

  context 'when the feature flag is disabled' do
    before do
      stub_feature_flags(scan_profile_namespace_project_counts: false)
    end

    it 'returns null' do
      post_graphql(query, current_user: user)

      expect(returned_profile['projectCountInNamespace']).to be_nil
    end

    it 'still returns the root-wide count' do
      post_graphql(query, current_user: user)

      expect(returned_profile['projectCount']).to eq(3)
    end
  end

  context 'when the profile is requested outside a group' do
    let(:query) do
      graphql_query_for(
        :project,
        { full_path: subgroup_project.full_path },
        query_graphql_field(:security_scan_profiles, {}, 'name projectCountInNamespace')
      )
    end

    it 'returns null, since there is no namespace to scope to' do
      post_graphql(query, current_user: user)

      profile = graphql_data_at(:project, :security_scan_profiles).first

      expect(profile['projectCountInNamespace']).to be_nil
    end
  end
end
