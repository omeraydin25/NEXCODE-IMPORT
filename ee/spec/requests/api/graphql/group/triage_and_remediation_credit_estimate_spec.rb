# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Querying a group\'s triage and remediation credit estimate', feature_category: :security_testing_configuration do
  include GraphqlHelpers
  using RSpec::Parameterized::TableSyntax

  let_it_be(:group) { create(:group) }
  let_it_be(:project) { create(:project, group: group) }
  let_it_be(:maintainer) { create(:user, maintainer_of: group) }
  let_it_be(:guest) { create(:user, guest_of: group) }

  let(:current_user) { maintainer }
  let(:arguments) do
    {
      project_ids: [project.to_global_id.to_s],
      triggers: [
        {
          trigger_type: :SAST_FALSE_POSITIVE,
          configuration: {
            triage_and_remediation: { sast_false_positive: { run_mode: :AUTO, severity_level: :MEDIUM } }
          }
        },
        { trigger_type: :VULNERABILITY_ENRICHMENT }
      ]
    }
  end

  let(:query) do
    graphql_query_for(:group, { full_path: group.full_path },
      query_graphql_field(:triage_and_remediation_credit_estimate, arguments,
        'triggers { triggerType runs credits } windowDays sampled'))
  end

  let(:estimate) { graphql_data_at(:group, :triage_and_remediation_credit_estimate) }

  before do
    stub_licensed_features(security_dashboard: true, security_scan_profiles: true)
  end

  it 'returns the estimate for the given projects and trigger configuration', :aggregate_failures do
    create(:analyzer_project_status, :sast, project: project)
    create(:vulnerability_statistic, project: project, high: 1)

    expect_next_instance_of(Security::ScanProfiles::CreditEstimateService, hash_including(
      group: group,
      current_user: maintainer,
      project_ids: [project.id],
      triggers: {
        sast_false_positive: { run_mode: 'auto', severity_level: 'medium' },
        # A trigger without configuration gets the defaults, like a saved profile.
        vulnerability_enrichment: { run_mode: 'auto', severity_level: 'medium' }
      }
    )).and_call_original

    post_graphql(query, current_user: current_user)

    expect(graphql_errors).to be_nil
    expect(estimate).to eq(
      'triggers' => [
        { 'triggerType' => 'SAST_FALSE_POSITIVE', 'runs' => 1, 'credits' => 1 },
        { 'triggerType' => 'VULNERABILITY_ENRICHMENT', 'runs' => 20, 'credits' => 160 }
      ],
      'windowDays' => 30,
      'sampled' => false
    )
  end

  context 'when the estimate is requested for more than one group' do
    let_it_be(:other_group) { create(:group, maintainers: maintainer) }

    let(:query) do
      field = query_graphql_field(:triage_and_remediation_credit_estimate,
        { triggers: [{ trigger_type: :VULNERABILITY_ENRICHMENT }] }, 'windowDays')

      <<~GQL
        query {
          first: group(fullPath: "#{group.full_path}") { #{field} }
          second: group(fullPath: "#{other_group.full_path}") { #{field} }
        }
      GQL
    end

    it 'returns an error' do
      post_graphql(query, current_user: current_user)

      expect_graphql_errors_to_include(
        '"triageAndRemediationCreditEstimate" field can be requested only for 1 Group(s) at a time.')
    end
  end

  context 'when project IDs are omitted' do
    let(:arguments) { { triggers: [{ trigger_type: :VULNERABILITY_ENRICHMENT }] } }

    it 'estimates for all projects in the group', :aggregate_failures do
      expect_next_instance_of(Security::ScanProfiles::CreditEstimateService,
        hash_including(group: group, project_ids: nil)).and_call_original

      post_graphql(query, current_user: current_user)

      expect(graphql_errors).to be_nil
      expect(estimate).to include('windowDays' => 30, 'sampled' => false)
    end
  end

  context 'when a configuration value is null' do
    let(:arguments) do
      {
        triggers: [{
          trigger_type: :SAST_FALSE_POSITIVE,
          configuration: { triage_and_remediation: { sast_false_positive: { severity_level: nil, run_mode: nil } } }
        }]
      }
    end

    it 'uses the default', :aggregate_failures do
      expect_next_instance_of(Security::ScanProfiles::CreditEstimateService, hash_including(
        triggers: { sast_false_positive: { run_mode: 'auto', severity_level: 'medium' } }
      )).and_call_original

      post_graphql(query, current_user: current_user)

      expect(graphql_errors).to be_nil
    end
  end

  context 'when a configuration does not match its trigger type' do
    let(:arguments) do
      {
        triggers: [{
          trigger_type: :SAST_FALSE_POSITIVE,
          configuration: { triage_and_remediation: { vulnerability_enrichment: { run_mode: :AUTO } } }
        }]
      }
    end

    it 'returns an error' do
      post_graphql(query, current_user: current_user)

      expect_graphql_errors_to_include("Configuration 'vulnerability_enrichment' does not match trigger type")
    end
  end

  context 'when the feature flag is disabled' do
    before do
      stub_feature_flags(triage_and_remediation_credit_estimate: false)
    end

    it 'returns null for the field', :aggregate_failures do
      post_graphql(query, current_user: current_user)

      expect(graphql_errors).to be_nil
      expect(graphql_data_at(:group)).to include('triageAndRemediationCreditEstimate' => nil)
    end
  end

  context 'when the user cannot read security resources' do
    let(:current_user) { guest }

    it 'returns null for the field', :aggregate_failures do
      post_graphql(query, current_user: current_user)

      expect(graphql_errors).to be_nil
      expect(graphql_data_at(:group)).to include('triageAndRemediationCreditEstimate' => nil)
    end
  end

  context 'when the user can only read security resources or scan profiles' do
    where(:security_dashboard, :security_scan_profiles) do
      true  | false
      false | true
    end

    with_them do
      before do
        stub_licensed_features(security_dashboard: security_dashboard, security_scan_profiles: security_scan_profiles)
      end

      it 'returns null for the field', :aggregate_failures do
        post_graphql(query, current_user: current_user)

        expect(graphql_errors).to be_nil
        expect(graphql_data_at(:group)).to include('triageAndRemediationCreditEstimate' => nil)
      end
    end
  end

  it_behaves_like 'authorizing granular token permissions for GraphQL',
    %i[read_group read_security_scan_profiles] do
    let(:user) { maintainer }
    let(:boundary_object) { group }
    let(:request) { post_graphql(query, token: { personal_access_token: pat }) }
  end

  it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
    %i[read_group read_security_scan_profiles] do
    let(:user) { maintainer }
    let(:boundary_object) { group }
    let(:request) { post_graphql(query, token: { personal_access_token: pat }) }
    let(:skipped_data_path) { %i[group triage_and_remediation_credit_estimate window_days] }
  end
end
