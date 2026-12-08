# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Query.project(fullPath).dependencies', feature_category: :dependency_management do
  include ApiHelpers
  include GraphqlHelpers

  let_it_be(:project) { create(:project) }
  let_it_be(:pipeline) { create(:ci_pipeline, project: project) }
  let_it_be(:current_user) { create(:user, developer_of: project) }
  let_it_be(:variables) { { full_path: project.full_path } }
  let_it_be(:fields) do
    <<~FIELDS
      id
      name
      version
      componentVersion {
        id
        version
      }
      packager
      location {
        blobPath
        path
      }
      licenses {
        name
        spdxIdentifier
        url
      }
    FIELDS
  end

  let(:query) { pagination_query }

  let!(:occurrences) { create_list(:sbom_occurrence, 5, project: project, pipeline: pipeline) }
  let(:nodes_path) { %i[project dependencies nodes] }

  def pagination_query(params = {})
    nodes = query_nodes(:dependencies, fields, include_pagination_info: true, args: params)
    graphql_query_for(:project, variables, nodes)
  end

  def package_manager_enum(value)
    Types::Sbom::PackageManagerEnum.values.find { |_, custom_value| custom_value.value == value }.first
  end

  before do
    stub_licensed_features(dependency_scanning: true, security_dashboard: true)
  end

  subject { post_graphql(query, current_user: current_user, variables: variables) }

  context 'with quarantine', quarantine: 'https://gitlab.com/gitlab-org/gitlab/-/issues/545088' do
    it_behaves_like 'sbom dependency node'
  end

  it 'returns the expected dependency data with all fields' do
    subject

    actual = graphql_data_at(:project, :dependencies, :nodes)
    expected = occurrences.map do |occurrence|
      {
        'id' => occurrence.to_gid.to_s,
        'name' => occurrence.name,
        'version' => occurrence.version,
        'componentVersion' => {
          'id' => occurrence.component_version.to_gid.to_s,
          'version' => occurrence.component_version.version
        },
        'packager' => package_manager_enum(occurrence.packager),
        'location' => {
          'blobPath' => "/#{project.full_path}/-/blob/#{occurrence.commit_sha}/#{occurrence.source.input_file_path}",
          'path' => occurrence.source.input_file_path
        },
        'licenses' => occurrence.licenses.map do |license|
          {
            'name' => license['name'],
            'spdxIdentifier' => license['spdx_identifier'],
            'url' => license['url']
          }
        end
      }
    end

    expect(actual).to match_array(expected)
  end

  it_behaves_like 'when dependencies graphql query sorted paginated'
  it_behaves_like 'when dependencies graphql query sorted by license'

  context 'when dependencies have no source data' do
    let!(:occurrences) { create_list(:sbom_occurrence, 5, project: project, source: nil, pipeline: pipeline) }

    it 'returns nil for data which originates from a source' do
      subject

      actual = graphql_data_at(:project, :dependencies, :nodes)
      expected = occurrences.map do |occurrence|
        {
          'id' => occurrence.to_gid.to_s,
          'name' => occurrence.name,
          'version' => occurrence.version,
          'componentVersion' => {
            'id' => occurrence.component_version.to_gid.to_s,
            'version' => occurrence.component_version.version
          },
          'packager' => nil,
          'location' => {
            'blobPath' => nil,
            'path' => nil
          },
          'licenses' => occurrence.licenses.map do |license|
            {
              'name' => license['name'],
              'spdxIdentifier' => license['spdx_identifier'],
              'url' => license['url']
            }
          end
        }
      end

      expect(actual).to match_array(expected)
    end
  end

  context 'when dependencies have no version data' do
    let!(:occurrences) do
      create_list(:sbom_occurrence, 5, project: project, component_version: nil, pipeline: pipeline)
    end

    it 'returns a nil version' do
      subject

      actual = graphql_data_at(:project, :dependencies, :nodes)
      expected = occurrences.map do |occurrence|
        {
          'id' => occurrence.to_gid.to_s,
          'name' => occurrence.name,
          'version' => nil,
          'componentVersion' => nil,
          'packager' => package_manager_enum(occurrence.packager),
          'location' => {
            'blobPath' => "/#{project.full_path}/-/blob/#{occurrence.commit_sha}/#{occurrence.source.input_file_path}",
            'path' => occurrence.source.input_file_path
          },
          'licenses' => occurrence.licenses.map do |license|
            {
              'name' => license['name'],
              'spdxIdentifier' => license['spdx_identifier'],
              'url' => license['url']
            }
          end
        }
      end

      expect(actual).to match_array(expected)
    end
  end

  describe "hasDependencyPaths field" do
    let_it_be(:fields) do
      <<~FIELDS
        hasDependencyPaths
      FIELDS
    end

    it 'avoids N+1 database queries', quarantine: 'https://gitlab.com/gitlab-org/gitlab/-/issues/567758' do
      parent = occurrences.first

      # create 1 occurrence and 1 graph path
      occ = create(:sbom_occurrence, project: project, pipeline: pipeline)
      create(:sbom_graph_path, descendant: occ, ancestor: parent, project: project)

      # capture control query count the current set of occurrences
      post_graphql(query, current_user: current_user, variables: variables)
      control_count = ActiveRecord::QueryRecorder.new do
        post_graphql(query, current_user: current_user, variables: variables)
      end.count

      # create multiple occurrences
      occurrence_list = create_list(:sbom_occurrence, 5, project: project, pipeline: pipeline)
      occurrence_list.each do |occ|
        create(:sbom_graph_path, descendant: occ, ancestor: parent, project: project)
      end

      expect do
        post_graphql(query, current_user: current_user, variables: variables)
      end.not_to exceed_query_limit(control_count)
    end
  end

  describe 'vulnerabilities and vulnerabilityCount fields' do
    let_it_be(:fields) do
      <<~FIELDS
        id
        vulnerabilityCount
        vulnerabilities(first: 2) {
          pageInfo { hasNextPage }
          nodes { id policyViolations }
        }
      FIELDS
    end

    def link_vulnerabilities(occurrence, count)
      create_list(:vulnerability, count, :with_finding, project: project).each do |vulnerability|
        create(:sbom_occurrences_vulnerability, occurrence: occurrence, vulnerability: vulnerability, project: project)
      end
    end

    it 'returns one page of vulnerabilities and the full count for each dependency' do
      occurrences.each { |occurrence| link_vulnerabilities(occurrence, 3) }

      subject

      expect(graphql_data_at(*nodes_path)).to all(include(
        'vulnerabilityCount' => 3,
        'vulnerabilities' => include('pageInfo' => { 'hasNextPage' => true }, 'nodes' => have_attributes(size: 2))
      ))
    end

    it 'gives every dependency its own next page when they share one cursor', :aggregate_failures do
      vulnerability_ids = occurrences.first(2).to_h do |occurrence|
        [occurrence.to_gid.to_s, link_vulnerabilities(occurrence, 3).map { |vulnerability| vulnerability.to_gid.to_s }]
      end

      cursor = vulnerability_pages.dig(vulnerability_ids.each_key.first, 'pageInfo', 'endCursor')
      second_pages = vulnerability_pages(after: cursor)

      vulnerability_ids.each do |dependency_id, ids|
        expect(second_pages.dig(dependency_id, 'nodes')).to eq([{ 'id' => ids.last }])
      end
    end

    def vulnerability_pages(after: nil)
      args = after ? %(first: 2, after: "#{after}") : 'first: 2'
      selection = "dependencies { nodes { id vulnerabilities(#{args}) { pageInfo { endCursor } nodes { id } } } }"

      post_graphql(graphql_query_for(:project, variables, selection), current_user: current_user)

      graphql_data_at(*nodes_path).to_h { |node| [node['id'], node['vulnerabilities']] }
    end

    context 'with page arguments' do
      where(:page_args) { ['first: 2', 'last: 2'] }

      with_them do
        let(:fields) { "id vulnerabilityCount vulnerabilities(#{page_args}) { nodes { id policyViolations } }" }

        it 'does not add queries per dependency' do
          occurrences.first(2).each { |occurrence| link_vulnerabilities(occurrence, 3) }
          post_graphql(query, current_user: current_user, variables: variables)

          control = ActiveRecord::QueryRecorder.new do
            post_graphql(query, current_user: current_user, variables: variables)
          end

          occurrences.drop(2).each { |occurrence| link_vulnerabilities(occurrence, 3) }

          expect do
            post_graphql(query, current_user: current_user, variables: variables)
          end.not_to exceed_query_limit(control)
        end
      end
    end
  end

  describe "trackedRefsCount field" do
    let_it_be(:fields) do
      <<~FIELDS
        id
        trackedRefsCount
      FIELDS
    end

    it 'returns the count of tracked refs for each dependency' do
      occurrence_with_refs = occurrences.first
      create_list(:sbom_occurrence_ref, 3, occurrence: occurrence_with_refs, project: project, pipeline: pipeline)

      subject

      actual = graphql_data_at(:project, :dependencies, :nodes)
      with_refs = actual.find { |node| node['id'] == occurrence_with_refs.to_gid.to_s }

      expect(with_refs['trackedRefsCount']).to eq(3)
    end

    it 'avoids N+1 database queries' do
      parent = occurrences.first
      create(:sbom_occurrence_ref, occurrence: parent, project: project, pipeline: pipeline)

      # capture control query count for the current set of occurrences
      post_graphql(query, current_user: current_user, variables: variables)
      control_count = ActiveRecord::QueryRecorder.new do
        post_graphql(query, current_user: current_user, variables: variables)
      end.count

      # create multiple occurrences, each with their own tracked ref
      occurrence_list = create_list(:sbom_occurrence, 5, project: project, pipeline: pipeline)
      occurrence_list.each do |occ|
        create(:sbom_occurrence_ref, occurrence: occ, project: project, pipeline: pipeline)
      end

      expect do
        post_graphql(query, current_user: current_user, variables: variables)
      end.not_to exceed_query_limit(control_count)
    end
  end

  it_behaves_like 'when dependencies graphql query filtered by component name'
  it_behaves_like 'when dependencies graphql query filtered by source type'
  it_behaves_like 'when dependencies graphql query sorted by severity'
  it_behaves_like 'when dependencies graphql query sorted by name'
  it_behaves_like 'when dependencies graphql query sorted by packager'
  it_behaves_like 'when dependencies graphql query filtered by component versions'
  it_behaves_like 'when dependencies graphql query filtered by not component versions'
  it_behaves_like 'when dependencies graphql query filtered by policy violations'

  describe 'policyViolations field on licenses' do
    let_it_be(:license_spdx) { 'MIT' }
    let_it_be(:another_license_spdx) { 'Apache-2.0' }
    let_it_be(:occurrence_with_dismissal) do
      create(:sbom_occurrence, project: project, pipeline: pipeline, licenses: [
        { 'name' => 'MIT License', 'spdx_identifier' => license_spdx, 'url' => 'https://opensource.org/licenses/MIT' }
      ])
    end

    let_it_be(:occurrence_without_dismissal) do
      create(:sbom_occurrence, project: project, pipeline: pipeline, licenses: [
        { 'name' => 'Apache License 2.0', 'spdx_identifier' => another_license_spdx, 'url' => 'https://www.apache.org/licenses/LICENSE-2.0' }
      ])
    end

    let_it_be(:merge_request) do
      create(:merge_request, target_project: project, source_project: project, source_branch: 'feature-dismissal')
    end

    let_it_be(:security_policy) do
      create(:security_policy, name: 'Test Security Policy',
        security_orchestration_policy_configuration: create(:security_orchestration_policy_configuration,
          security_policy_management_project: project))
    end

    let_it_be(:policy_dismissal) do
      create(:policy_dismissal,
        project: project,
        merge_request: merge_request,
        security_policy: security_policy,
        license_occurrence_uuids: [occurrence_with_dismissal.uuid],
        licenses: { 'MIT License' => [license_spdx] },
        status: :preserved)
    end

    let_it_be(:fields) do
      <<~FIELDS
        id
        name
        licenses {
          name
          spdxIdentifier
          policyViolations {
            id
            securityPolicy {
              id
              name
            }
          }
        }
      FIELDS
    end

    it 'returns policy dismissals for licenses' do
      subject

      actual = graphql_data_at(:project, :dependencies, :nodes)
      dependency_with_dismissal = actual.find { |node| node['id'] == occurrence_with_dismissal.to_gid.to_s }
      dependency_without_dismissal = actual.find { |node| node['id'] == occurrence_without_dismissal.to_gid.to_s }

      expect(dependency_with_dismissal['licenses'].first['policyViolations']).to contain_exactly(
        {
          'id' => policy_dismissal.to_gid.to_s,
          'securityPolicy' => {
            'id' => security_policy.to_gid.to_s,
            'name' => 'Test Security Policy'
          }
        }
      )

      expect(dependency_without_dismissal['licenses'].first['policyViolations']).to be_empty
    end

    context 'when multiple dismissals exist for the same license' do
      let_it_be(:another_merge_request) do
        create(:merge_request, target_project: project, source_project: project, source_branch: 'feature-another')
      end

      let_it_be(:another_security_policy) do
        create(:security_policy, name: 'Another Policy',
          security_orchestration_policy_configuration: create(:security_orchestration_policy_configuration,
            security_policy_management_project: project))
      end

      let_it_be(:another_policy_dismissal) do
        create(:policy_dismissal,
          project: project,
          merge_request: another_merge_request,
          security_policy: another_security_policy,
          license_occurrence_uuids: [occurrence_with_dismissal.uuid],
          licenses: { 'MIT License' => [license_spdx] },
          status: :preserved)
      end

      it 'returns all policy dismissals for the license' do
        subject

        actual = graphql_data_at(:project, :dependencies, :nodes)
        dependency_with_dismissal = actual.find { |node| node['id'] == occurrence_with_dismissal.to_gid.to_s }

        expect(dependency_with_dismissal['licenses'].first['policyViolations']).to contain_exactly(
          {
            'id' => policy_dismissal.to_gid.to_s,
            'securityPolicy' => {
              'id' => security_policy.to_gid.to_s,
              'name' => 'Test Security Policy'
            }
          },
          {
            'id' => another_policy_dismissal.to_gid.to_s,
            'securityPolicy' => {
              'id' => another_security_policy.to_gid.to_s,
              'name' => 'Another Policy'
            }
          }
        )
      end
    end

    context 'when dismissal has no security policy' do
      let_it_be(:mr_without_policy) do
        create(:merge_request, target_project: project, source_project: project, source_branch: 'feature-no-policy')
      end

      let_it_be(:dismissal_without_policy) do
        create(:policy_dismissal,
          project: project,
          merge_request: mr_without_policy,
          security_policy: nil,
          license_occurrence_uuids: [occurrence_without_dismissal.uuid],
          licenses: { 'Apache License 2.0' => [another_license_spdx] },
          status: :preserved)
      end

      it 'returns null for security policy fields' do
        subject

        actual = graphql_data_at(:project, :dependencies, :nodes)
        dependency = actual.find { |node| node['id'] == occurrence_without_dismissal.to_gid.to_s }

        expect(dependency['licenses'].first['policyViolations']).to contain_exactly(
          {
            'id' => dismissal_without_policy.to_gid.to_s,
            'securityPolicy' => nil
          }
        )
      end
    end

    context 'when dependency has multiple licenses with different dismissals' do
      let_it_be(:multi_license_occurrence) do
        create(:sbom_occurrence, project: project, pipeline: pipeline, licenses: [
          { 'name' => 'MIT License', 'spdx_identifier' => 'MIT', 'url' => 'https://opensource.org/licenses/MIT' },
          { 'name' => 'GPL-3.0', 'spdx_identifier' => 'GPL-3.0', 'url' => 'https://www.gnu.org/licenses/gpl-3.0.html' }
        ])
      end

      let_it_be(:mit_dismissal_mr) do
        create(:merge_request, target_project: project, source_project: project, source_branch: 'feature-mit')
      end

      let_it_be(:gpl_dismissal_mr) do
        create(:merge_request, target_project: project, source_project: project, source_branch: 'feature-gpl')
      end

      let_it_be(:mit_dismissal) do
        create(:policy_dismissal,
          project: project,
          merge_request: mit_dismissal_mr,
          security_policy: security_policy,
          license_occurrence_uuids: [multi_license_occurrence.uuid],
          licenses: { 'MIT License' => ['MIT'] },
          status: :preserved)
      end

      let_it_be(:gpl_dismissal) do
        create(:policy_dismissal,
          project: project,
          merge_request: gpl_dismissal_mr,
          security_policy: security_policy,
          license_occurrence_uuids: [multi_license_occurrence.uuid],
          licenses: { 'GPL-3.0' => ['GPL-3.0'] },
          status: :preserved)
      end

      it 'returns dismissals only for the matching license' do
        subject

        actual = graphql_data_at(:project, :dependencies, :nodes)
        dependency = actual.find { |node| node['id'] == multi_license_occurrence.to_gid.to_s }

        mit_license = dependency['licenses'].find { |l| l['name'] == 'MIT License' }
        gpl_license = dependency['licenses'].find { |l| l['name'] == 'GPL-3.0' }

        expect(mit_license['policyViolations']).to contain_exactly(
          {
            'id' => mit_dismissal.to_gid.to_s,
            'securityPolicy' => {
              'id' => security_policy.to_gid.to_s,
              'name' => 'Test Security Policy'
            }
          }
        )

        expect(gpl_license['policyViolations']).to contain_exactly(
          {
            'id' => gpl_dismissal.to_gid.to_s,
            'securityPolicy' => {
              'id' => security_policy.to_gid.to_s,
              'name' => 'Test Security Policy'
            }
          }
        )
      end
    end

    it 'avoids N+1 database queries' do
      2.times do |i|
        occ = create(:sbom_occurrence, project: project, pipeline: pipeline, licenses: [
          { 'name' => "License-#{i}", 'spdx_identifier' => "LIC-#{i}", 'url' => "https://example.com/license-#{i}" }
        ])
        mr = create(:merge_request,
          target_project: project,
          source_project: project,
          source_branch: "feature-n1-#{i}")
        create(:policy_dismissal,
          project: project,
          merge_request: mr,
          security_policy: security_policy,
          license_occurrence_uuids: [occ.uuid],
          licenses: { "License-#{i}" => ["LIC-#{i}"] },
          status: :preserved)
      end

      expect do
        post_graphql(query, current_user: current_user, variables: variables)
      end.not_to(
        exceed_query_limit(1).for_query(/SELECT "security_policy_dismissals"\.\* FROM "security_policy_dismissals"/)
      )
    end
  end

  describe 'licenses field in a group with security policy configurations', :use_clean_rails_memory_store_caching do
    let_it_be(:group) { create(:group) }
    let_it_be(:group_project) { create(:project, group: group) }
    let_it_be(:group_pipeline) { create(:ci_pipeline, project: group_project) }
    let_it_be(:policy_configuration) do
      create(:security_orchestration_policy_configuration, :namespace, namespace: group)
    end

    let(:fields) { 'name packager location { blobPath path } licenses { name spdxIdentifier url }' }
    let(:query) do
      graphql_query_for(:project, { full_path: group_project.full_path }, query_nodes(:dependencies, fields))
    end

    before_all do
      group_project.add_developer(current_user)
    end

    before do
      stub_licensed_features(dependency_scanning: true, security_dashboard: true,
        security_orchestration_policies: true)

      # The policy YAML is read from Gitaly on a cache miss; steady state is a cache hit.
      policy_configuration.policy_hash
    end

    it 'checks the license overrides experiment once per request, not once per dependency' do
      create(:sbom_occurrence, :mit, project: group_project, pipeline: group_pipeline)
      post_graphql(query, current_user: current_user) # warm up per-process caches

      control = ActiveRecord::QueryRecorder.new(skip_cached: false) do
        post_graphql(query, current_user: current_user)
      end

      create_list(:sbom_occurrence, 3, :mit, project: group_project, pipeline: group_pipeline)

      expect do
        post_graphql(query, current_user: current_user)
      end.not_to exceed_all_query_limit(control)

      expect(graphql_data_at(:project, :dependencies, :nodes).size).to eq(4)
    end
  end

  describe 'trackedRefIds filter' do
    let_it_be(:tracked_context) { create(:security_project_tracked_context, project: project) }

    let(:query) do
      graphql_query_for(:project, variables,
        query_nodes(:dependencies, 'id', args: { tracked_ref_ids: [tracked_context.to_global_id] }))
    end

    context 'when vulnerabilities_across_contexts feature flag is disabled' do
      before do
        stub_feature_flags(vulnerabilities_across_contexts: false)
      end

      it 'returns an error' do
        subject

        expect_graphql_errors_to_include('The vulnerabilities_across_contexts feature flag is not enabled.')
      end
    end

    context 'when vulnerabilities_across_contexts feature flag is enabled' do
      before do
        stub_feature_flags(vulnerabilities_across_contexts: true)
      end

      # Only Elasticsearch applies the filter, so an instance that cannot serve the index has to
      # say so rather than answer with a list the filter was never applied to.
      it 'returns an error when the index cannot serve the request' do
        subject

        expect_graphql_errors_to_include('The tracked_ref_ids filter is not available.')
      end

      context 'when the index is available', :elastic_delete_by_query, :elasticsearch_settings_enabled do
        before do
          ensure_elasticsearch_index!
        end

        it 'does not return an error' do
          subject

          expect_graphql_errors_to_be_empty
        end

        # Nested so the index is available and the flag is the only thing withholding the filter.
        context 'when the tracked-ref routing flag is disabled' do
          before do
            stub_feature_flags(project_dependency_tracked_ref: false)
          end

          it 'returns an error' do
            subject

            expect_graphql_errors_to_include('The tracked_ref_ids filter is not available.')
          end
        end
      end
    end
  end

  describe 'trackedRefsScope filter' do
    let(:query) do
      graphql_query_for(:project, variables,
        query_nodes(:dependencies, 'id', args: { tracked_refs_scope: :DEFAULT_BRANCHES }))
    end

    context 'when vulnerabilities_across_contexts feature flag is disabled' do
      before do
        stub_feature_flags(vulnerabilities_across_contexts: false)
      end

      it 'returns an error' do
        subject

        expect_graphql_errors_to_include('The vulnerabilities_across_contexts feature flag is not enabled.')
      end
    end

    context 'when vulnerabilities_across_contexts feature flag is enabled' do
      before do
        stub_feature_flags(vulnerabilities_across_contexts: true)
      end

      it 'returns an error when the index cannot serve the request' do
        subject

        expect_graphql_errors_to_include('The tracked_refs_scope filter is not available.')
      end

      context 'when the index is available', :elastic_delete_by_query, :elasticsearch_settings_enabled do
        before do
          ensure_elasticsearch_index!
        end

        it 'does not return an error' do
          subject

          expect_graphql_errors_to_be_empty
        end

        # Nested so the index is available and the flag is the only thing withholding the filter.
        context 'when the tracked-ref routing flag is disabled' do
          before do
            stub_feature_flags(project_dependency_tracked_ref: false)
          end

          it 'returns an error' do
            subject

            expect_graphql_errors_to_include('The tracked_refs_scope filter is not available.')
          end
        end
      end
    end
  end

  describe 'reachability field' do
    let_it_be(:default_context) { create(:security_project_tracked_context, :default, project: project) }
    let_it_be(:feature_context) { create(:security_project_tracked_context, :tracked, project: project) }
    let_it_be(:occurrence) { create(:sbom_occurrence, project: project, pipeline: pipeline) }

    let(:args) { {} }
    let(:query) do
      graphql_query_for(:project, variables, query_nodes(:dependencies, 'id reachability', args: args))
    end

    let(:reachability) do
      graphql_data_at(:project, :dependencies, :nodes)
        .find { |node| node['id'] == occurrence.to_gid.to_s }['reachability']
    end

    before_all do
      create(:sbom_occurrence_ref, occurrence: occurrence, project: project, tracked_context: default_context,
        reachability: :not_found)
      create(:sbom_occurrence_ref, occurrence: occurrence, project: project, tracked_context: feature_context,
        reachability: :in_use)
    end

    before do
      stub_feature_flags(vulnerabilities_across_contexts: true)
    end

    it 'returns the default branch value when no ref filter is given' do
      subject

      expect(reachability).to eq('NOT_FOUND')
    end

    context 'when filtered by a tracked ref', :elastic_delete_by_query, :elasticsearch_settings_enabled do
      let(:args) { { tracked_ref_ids: [feature_context.to_global_id] } }

      before do
        ::Elastic::ProcessBookkeepingService.track!(*::Sbom::OccurrenceRef.by_occurrence(occurrence.id).to_a)
        ensure_elasticsearch_index!
      end

      it 'returns the value for that ref' do
        subject

        expect(reachability).to eq('IN_USE')
      end
    end

    context 'when the refs have no reachability written yet' do
      before do
        Sbom::OccurrenceRef.by_occurrence(occurrence.id).update_all(reachability: nil)
        Sbom::Occurrence.id_in(occurrence.id).update_all(reachability: Enums::Sbom.reachability_types[:in_use])
      end

      it 'falls back to the occurrence value' do
        subject

        expect(reachability).to eq('IN_USE')
      end
    end

    it 'does not add a query per dependency' do
      post_graphql(query, current_user: current_user, variables: variables)
      control = ActiveRecord::QueryRecorder.new { post_graphql(query, current_user: current_user, variables: variables) }

      create(:sbom_occurrence, :with_refs, project: project, pipeline: pipeline, tracked_contexts: [default_context])

      expect { post_graphql(query, current_user: current_user, variables: variables) }
        .not_to exceed_query_limit(control)
    end
  end

  describe 'malware filter combined with tracked refs' do
    let_it_be(:default_context) { create(:security_project_tracked_context, :default, project: project) }
    let_it_be(:non_default_context) { create(:security_project_tracked_context, project: project) }

    let(:conflict_error) { 'The malware filter cannot be combined with non-default tracked refs.' }
    let(:query) { graphql_query_for(:project, variables, query_nodes(:dependencies, 'id', args: args)) }

    context 'when combined with the ALL_REFS scope' do
      let(:args) { { malware: true, tracked_refs_scope: :ALL_REFS } }

      it 'returns an error' do
        subject

        expect_graphql_errors_to_include(conflict_error)
      end
    end

    context 'when combined with a non-default tracked ref' do
      let(:args) { { malware: true, tracked_ref_ids: [non_default_context.to_global_id] } }

      it 'returns an error' do
        subject

        expect_graphql_errors_to_include(conflict_error)
      end
    end

    context 'when combined with only default tracked refs', :elastic_delete_by_query, :elasticsearch_settings_enabled do
      let_it_be(:default_occurrence) do
        create(:sbom_occurrence, :with_refs, project: project, tracked_contexts: [default_context])
      end

      let(:args) { { malware: true, tracked_ref_ids: [default_context.to_global_id] } }

      before do
        ::Elastic::ProcessBookkeepingService.track!(*::Sbom::OccurrenceRef.all.to_a)
        ensure_elasticsearch_index!
      end

      it 'resolves without an error' do
        subject

        expect_graphql_errors_to_be_empty
      end
    end
  end

  describe 'malware field' do
    let_it_be(:fields) do
      <<~FIELDS
        id
        name
        malware
      FIELDS
    end

    before do
      stub_licensed_features(dependency_scanning: true, security_dashboard: true)
    end

    context 'when a dependency matches a malware advisory' do
      using RSpec::Parameterized::TableSyntax

      let(:occurrence) { occurrences.first }

      def malware_for(occurrence)
        post_graphql(query, current_user: current_user, variables: variables)

        graphql_data_at(:project, :dependencies, :nodes)
          .find { |n| n['id'] == occurrence.to_gid.to_s }
          &.fetch('malware')
      end

      where(:case_name, :withdrawn_date, :expected) do
        'the advisory is active'          | nil          | true
        'the advisory has been withdrawn' | Date.current | false
      end

      with_them do
        before do
          create(:pm_malware_affected_package,
            malware_advisory: create(:pm_malware_advisory, withdrawn_date: withdrawn_date),
            purl_type: occurrence.purl_type,
            package_name: occurrence.name,
            affected_range: "=#{occurrence.version}")
        end

        it 'reports the expected malware status' do
          expect(malware_for(occurrence)).to be expected
        end
      end
    end

    context 'when the feature flag is enabled and no advisory matches' do
      it 'returns false' do
        post_graphql(query, current_user: current_user, variables: variables)

        expect(graphql_data_at(:project, :dependencies, :nodes).first['malware']).to be false
      end
    end

    it 'resolves the whole page with a single advisory lookup' do
      occurrences.each do |occ|
        create(:pm_malware_affected_package,
          malware_advisory: create(:pm_malware_advisory),
          purl_type: occ.purl_type,
          package_name: occ.name,
          affected_range: "=#{occ.version}")
      end

      recorder = ActiveRecord::QueryRecorder.new do
        post_graphql(query, current_user: current_user, variables: variables)
      end

      nodes = graphql_data_at(:project, :dependencies, :nodes)

      # Asserted first so the query count below cannot pass vacuously: the field has to have
      # actually resolved for every node before one lookup is a meaningful claim.
      expect(nodes.count { |node| node['malware'] }).to eq(occurrences.size)
      expect(recorder.log.count { |sql| sql.include?('pm_malware_affected_packages') }).to eq(1)
    end

    context 'when querying multiple dependencies' do
      before do
        occurrences.each do |occurrence|
          vuln = create(:vulnerability, :with_finding, project: project)
          vuln.vulnerability_read.update!(identifier_names: ['CVE-2021-1234'])
          create(:sbom_occurrences_vulnerability, occurrence: occurrence, vulnerability: vuln)
        end
      end

      it 'avoids N+1 database queries on vulnerability_reads' do
        create_list(:sbom_occurrence, 3, project: project, pipeline: pipeline).each do |occurrence|
          vuln = create(:vulnerability, :with_finding, project: project)
          vuln.vulnerability_read.update!(identifier_names: ['CVE-2021-1234'])
          create(:sbom_occurrences_vulnerability, occurrence: occurrence, vulnerability: vuln)
        end

        expect do
          post_graphql(query, current_user: current_user, variables: variables)
        end.not_to(
          exceed_query_limit(1).for_query(/SELECT "vulnerability_reads"\.\* FROM "vulnerability_reads"/)
        )
      end
    end
  end
end
