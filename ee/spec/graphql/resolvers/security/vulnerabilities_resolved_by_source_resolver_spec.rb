# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Resolvers::Security::VulnerabilitiesResolvedBySourceResolver, feature_category: :vulnerability_management do
  include GraphqlHelpers

  let_it_be(:group) { create(:group) }
  let_it_be(:current_user) { create(:user, maintainer_of: group) }

  let(:args) { { start_date: Date.new(2026, 10, 1), end_date: Date.new(2026, 10, 31) } }
  let(:context) { { current_user: current_user } }

  subject(:resolved) { resolve(described_class, obj: group, args: args, ctx: context) }

  before do
    stub_licensed_features(security_dashboard: true)
    stub_ee_application_setting(elasticsearch_search: true, elasticsearch_indexing: true)
  end

  context 'with securityMetrics filters in the context' do
    let(:context) do
      { current_user: current_user, project_id: [1], report_type: %w[sast], tracked_ref_ids: [2] }
    end

    let(:counts) { [{ 'source' => 'ai', 'count' => 1 }, { 'source' => 'human', 'count' => 2 }] }

    it 'passes the dates and filters to the finder' do
      expect(::Search::AdvancedFinders::Security::Vulnerability::ResolvedBySourceFinder)
        .to receive(:new).with(group, {
          created_after: args[:start_date],
          created_before: args[:end_date],
          project_id: [1],
          report_type: %w[sast],
          security_project_tracked_context_id: [2]
        }).and_return(instance_double(
          ::Search::AdvancedFinders::Security::Vulnerability::ResolvedBySourceFinder, execute: counts
        ))

      expect(resolved).to eq(counts)
    end
  end

  context 'when the security_dashboard_resolved_by_source_chart feature flag is disabled' do
    let(:context) { { current_user: create(:user) } }

    before do
      stub_feature_flags(security_dashboard_resolved_by_source_chart: false)
    end

    it 'returns nil without authorizing' do
      expect(resolved).to be_nil
    end
  end

  context 'when advanced vulnerability management is not available' do
    before do
      stub_ee_application_setting(elasticsearch_search: false, elasticsearch_indexing: false)
    end

    it 'raises an argument error' do
      expect_graphql_error_to_be_created(
        Gitlab::Graphql::Errors::ArgumentError, 'Require advanced vulnerability management to be enabled!'
      ) { resolved }
    end
  end

  context 'when resolved for the instance security dashboard' do
    subject(:resolved) { resolve(described_class, obj: nil, args: args, ctx: context) }

    it 'raises an argument error' do
      expect_graphql_error_to_be_created(
        Gitlab::Graphql::Errors::ArgumentError, 'Require advanced vulnerability management to be enabled!'
      ) { resolved }
    end
  end

  context 'when the user cannot read security resources' do
    let(:context) { { current_user: create(:user) } }

    it 'raises a resource not available error' do
      expect_graphql_error_to_be_created(Gitlab::Graphql::Errors::ResourceNotAvailable) { resolved }
    end
  end

  context 'when the start date is after the end date' do
    let(:args) { { start_date: Date.new(2026, 10, 31), end_date: Date.new(2026, 10, 1) } }

    it 'raises an argument error' do
      expect_graphql_error_to_be_created(
        Gitlab::Graphql::Errors::ArgumentError, 'start date cannot be after end date'
      ) { resolved }
    end
  end
end
