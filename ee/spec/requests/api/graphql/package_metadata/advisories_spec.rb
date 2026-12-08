# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Querying package metadata advisories', feature_category: :software_composition_analysis do
  include GraphqlHelpers

  let_it_be(:user) { create(:user) }
  let_it_be(:advisory) do
    create(:pm_advisory, cve: 'CVE-2026-1234', identifiers: [
      { type: 'CVE', name: 'CVE-2026-1234', value: 'CVE-2026-1234', url: 'https://example.com/cve' }
    ])
  end

  let_it_be(:affected_package) do
    create(:pm_affected_package, advisory: advisory, purl_type: :npm, package_name: 'tar',
      affected_range: '<8.0.0', fixed_versions: %w[8.0.0], solution: 'Upgrade to version 8.0.0 or above.')
  end

  let(:fields) { 'advisoryXid identifiers { type name value url }' }

  before do
    stub_feature_flags(pm_advisory_graphql: true)
    stub_licensed_features(dependency_scanning: true)
  end

  describe 'packageMetadataAdvisory' do
    let(:query) { graphql_query_for(:package_metadata_advisory, { identifier: 'CVE-2026-1234' }, fields) }

    it 'returns the same fixed versions in any field order', :aggregate_failures do
      wildcard_advisory = create(:pm_advisory, identifiers: [
        { type: 'CVE', name: 'CVE-2026-7777', value: 'CVE-2026-7777', url: 'https://example.com/cve' }
      ])
      create(:pm_affected_package, advisory: wildcard_advisory, solution: nil, fixed_versions: ['*'])

      ['fixedVersions solution', 'solution fixedVersions'].each do |selection|
        post_graphql(
          graphql_query_for(:package_metadata_advisory, { identifier: 'CVE-2026-7777' },
            "affectedPackages { #{selection} }"),
          current_user: user
        )

        expect(graphql_data_at(:package_metadata_advisory, :affected_packages, 0)).to eq(
          'fixedVersions' => [], 'solution' => 'Unfortunately, there is no solution available yet.'
        )
      end
    end

    it 'returns the advisory and its identifiers' do
      post_graphql(query, current_user: user)

      expect(graphql_data_at(:package_metadata_advisory, :advisory_xid)).to eq(advisory.advisory_xid)
      expect(graphql_data_at(:package_metadata_advisory, :identifiers, :value)).to contain_exactly('CVE-2026-1234')
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL', :read_metadata do
      let(:boundary_object) { :instance }
      let(:request) { post_graphql(query, token: { personal_access_token: pat }) }
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type', :read_metadata do
      let(:boundary_object) { :instance }
      let(:request) { post_graphql(query, token: { personal_access_token: pat }) }
      let(:skipped_data_path) { %i[package_metadata_advisory identifiers] }
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type', :read_metadata do
      let(:boundary_object) { :instance }
      let(:request) do
        post_graphql(
          graphql_query_for(
            :package_metadata_advisory, { identifier: 'CVE-2026-1234' }, 'affectedPackages { packageName }'
          ),
          token: { personal_access_token: pat }
        )
      end

      let(:skipped_data_path) { %i[package_metadata_advisory affected_packages] }
    end
  end

  describe 'packageMetadataAdvisories' do
    let(:query) do
      graphql_query_for(:package_metadata_advisories, { identifiers: ['CVE-2026-1234'] }, "nodes { #{fields} }")
    end

    it 'returns the advisories' do
      post_graphql(query, current_user: user)

      expect(graphql_data_at(:package_metadata_advisories, :nodes, :advisory_xid))
        .to contain_exactly(advisory.advisory_xid)
    end

    it 'returns the affected packages' do
      query = graphql_query_for(:package_metadata_advisories, { identifiers: ['CVE-2026-1234'] },
        'nodes { affectedPackages { packageName purlType affectedRange fixedVersions solution distroVersion } }')

      post_graphql(query, current_user: user)

      expect(graphql_data_at(:package_metadata_advisories, :nodes, 0, :affected_packages)).to contain_exactly(
        'packageName' => 'tar', 'purlType' => 'npm', 'affectedRange' => '<8.0.0', 'fixedVersions' => %w[8.0.0],
        'solution' => 'Upgrade to version 8.0.0 or above.', 'distroVersion' => nil
      )
    end

    it 'avoids N+1 queries for affected packages' do
      query = graphql_query_for(:package_metadata_advisories, { identifiers: %w[CVE-2026-1234 CVE-2026-5678] },
        'nodes { advisoryXid affectedPackages { packageName } }')

      control = ActiveRecord::QueryRecorder.new { post_graphql(query, current_user: user) }

      other_advisory = create(:pm_advisory, cve: 'CVE-2026-5678', identifiers: [
        { type: 'CVE', name: 'CVE-2026-5678', value: 'CVE-2026-5678', url: 'https://example.com/cve' }
      ])
      create(:pm_affected_package, advisory: other_advisory, package_name: 'lodash')
      create(:pm_affected_package, advisory: other_advisory, package_name: 'minimist')

      expect { post_graphql(query, current_user: user) }.not_to exceed_query_limit(control)
      expect(graphql_data_at(:package_metadata_advisories, :nodes, :advisory_xid)).to contain_exactly(
        advisory.advisory_xid, other_advisory.advisory_xid
      )
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL', :read_metadata do
      let(:boundary_object) { :instance }
      let(:request) { post_graphql(query, token: { personal_access_token: pat }) }
    end
  end

  describe 'packageMetadataAdvisorySyncStatus' do
    let(:query) do
      graphql_query_for(:package_metadata_advisory_sync_status, {},
        'syncedRecently purlTypes { purlType status lastSyncedAt }')
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL', :read_metadata do
      let(:boundary_object) { :instance }
      let(:request) { post_graphql(query, token: { personal_access_token: pat }) }
    end
  end

  context 'with an ai_workflows token' do
    let_it_be(:oauth_access_token) { create(:oauth_access_token, user: user, scopes: [:ai_workflows]) }

    let(:all_fields) do
      <<~FIELDS
        advisoryXid createdAt cve cvssV2 cvssV3 description id publishedDate sourceXid title updatedAt urls
        identifiers { type name value url }
        affectedPackages { packageName purlType affectedRange fixedVersions solution }
      FIELDS
    end

    # @note An unauthorized nullable field returns null without an error, so check every value.
    def expect_all_fields_present(advisory_data)
      expect(advisory_data.values).to all(be_present)
      expect(advisory_data['identifiers'].flat_map(&:values)).to all(be_present)
      expect(advisory_data['affectedPackages'].flat_map(&:values)).to all(be_present)
    end

    it 'returns all fields of packageMetadataAdvisory', :aggregate_failures do
      query = graphql_query_for(:package_metadata_advisory, { identifier: 'CVE-2026-1234' }, all_fields)

      post_graphql(query, token: { oauth_access_token: oauth_access_token })

      expect(graphql_errors).to be_nil
      expect(graphql_data_at(:package_metadata_advisory, :advisory_xid)).to eq(advisory.advisory_xid)
      expect(graphql_data_at(:package_metadata_advisory, :identifiers, :value)).to contain_exactly('CVE-2026-1234')
      expect_all_fields_present(graphql_data_at(:package_metadata_advisory))
    end

    it 'returns all fields of packageMetadataAdvisories', :aggregate_failures do
      query = graphql_query_for(
        :package_metadata_advisories,
        { identifiers: ['CVE-2026-1234'] },
        "nodes { #{all_fields} } pageInfo { hasNextPage }"
      )

      post_graphql(query, token: { oauth_access_token: oauth_access_token })

      expect(graphql_errors).to be_nil
      expect(graphql_data_at(:package_metadata_advisories, :nodes, :advisory_xid))
        .to contain_exactly(advisory.advisory_xid)
      expect(graphql_data_at(:package_metadata_advisories, :nodes, :identifiers, :value))
        .to contain_exactly('CVE-2026-1234')
      expect(graphql_data_at(:package_metadata_advisories, :page_info, :has_next_page)).to be(false)
      expect_all_fields_present(graphql_data_at(:package_metadata_advisories, :nodes).first)
    end

    it 'returns an empty list from packageMetadataAdvisories when no advisory matches', :aggregate_failures do
      query = graphql_query_for(:package_metadata_advisories, { identifiers: ['CVE-9999-9999'] },
        'nodes { advisoryXid }')

      post_graphql(query, token: { oauth_access_token: oauth_access_token })

      expect(graphql_errors).to be_nil
      expect(graphql_data_at(:package_metadata_advisories, :nodes)).to eq([])
    end

    describe 'packageMetadataAdvisorySyncStatus' do
      let(:synced_at) { 30.minutes.ago.change(usec: 0) }
      let(:query) do
        graphql_query_for(:package_metadata_advisory_sync_status, {},
          'syncedRecently purlTypes { purlType status lastSyncedAt }')
      end

      before do
        stub_application_setting(package_metadata_purl_types: ::Enums::Sbom.purl_types.values_at(:npm, :deb))
      end

      it 'returns the sync status of each package type', :aggregate_failures do
        create(:pm_checkpoint, :v2, :advisories, purl_type: :npm, sequence: synced_at.to_i)
        create(:pm_checkpoint, :v2, :advisories, purl_type: :pypi, sequence: synced_at.to_i)

        post_graphql(query, token: { oauth_access_token: oauth_access_token })

        expect(graphql_errors).to be_nil
        expect(graphql_data_at(:package_metadata_advisory_sync_status, :synced_recently)).to be(true)
        expect(graphql_data_at(:package_metadata_advisory_sync_status, :purl_types)).to include(
          { 'purlType' => 'deb', 'status' => 'SYNCING', 'lastSyncedAt' => nil },
          { 'purlType' => 'npm', 'status' => 'READY', 'lastSyncedAt' => synced_at.iso8601 },
          { 'purlType' => 'pypi', 'status' => 'DISABLED', 'lastSyncedAt' => synced_at.iso8601 }
        )
      end

      it 'returns only the package types with the requested sync states', :aggregate_failures do
        create(:pm_checkpoint, :v2, :advisories, purl_type: :npm, sequence: synced_at.to_i)
        query = graphql_query_for(:package_metadata_advisory_sync_status, {},
          'purlTypes(status: [DISABLED, SYNCING]) { purlType status }')

        post_graphql(query, token: { oauth_access_token: oauth_access_token })

        purl_types = graphql_data_at(:package_metadata_advisory_sync_status, :purl_types)
        expect(graphql_errors).to be_nil
        expect(purl_types).to include({ 'purlType' => 'deb', 'status' => 'SYNCING' })
        expect(purl_types.pluck('status').uniq).to match_array(%w[DISABLED SYNCING])
      end

      it 'returns an error for more sync states than the maximum' do
        query = graphql_query_for(:package_metadata_advisory_sync_status, {},
          'purlTypes(status: [DISABLED, SYNCING, READY, READY]) { purlType }')

        post_graphql(query, token: { oauth_access_token: oauth_access_token })

        expect(graphql_errors).to include(a_hash_including('message' => a_string_including('too long')))
      end

      it 'is not synced recently when no enabled package type synced', :aggregate_failures do
        post_graphql(query, token: { oauth_access_token: oauth_access_token })

        expect(graphql_data_at(:package_metadata_advisory_sync_status, :synced_recently)).to be(false)
        expect(graphql_data_at(:package_metadata_advisory_sync_status, :purl_types))
          .to include({ 'purlType' => 'npm', 'status' => 'SYNCING', 'lastSyncedAt' => nil })
      end
    end

    context 'when access is not allowed' do
      {
        package_metadata_advisory: [{ identifier: 'CVE-2026-1234' }, 'advisoryXid'],
        package_metadata_advisories: [{ identifiers: ['CVE-2026-1234'] }, 'nodes { advisoryXid }'],
        package_metadata_advisory_sync_status: [{}, 'syncedRecently']
      }.each do |field, (args, selection)|
        context "with #{field}" do
          let(:query) { graphql_query_for(field, args, selection) }

          it 'returns null when the feature flag is disabled' do
            stub_feature_flags(pm_advisory_graphql: false)

            post_graphql(query, token: { oauth_access_token: oauth_access_token })

            expect(graphql_data_at(field)).to be_nil
          end

          it 'returns null without the dependency scanning license' do
            stub_licensed_features(dependency_scanning: false)

            post_graphql(query, token: { oauth_access_token: oauth_access_token })

            expect(graphql_data_at(field)).to be_nil
          end
        end
      end
    end
  end
end
