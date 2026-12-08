# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Value stream dashboard system dashboard', feature_category: :value_stream_management do
  let(:dashboard) { Analytics::CustomDashboards::SystemDashboardsLoader.find_by_slug('value_streams_dashboard') }
  let(:panels) { dashboard.config['panels'] }

  def panel(title)
    panels.find { |panel| panel['title'] == title }
  end

  it 'passes schema validation' do
    expect(dashboard.errors).to be_empty
  end

  describe 'the count panels on GLQL' do
    using RSpec::Parameterized::TableSyntax

    where(:title, :type) do
      'Merge requests' | 'MergeRequest'
      'Pipelines'      | 'Pipeline'
    end

    with_them do
      let(:data) { panel(title).dig('visualization', 'data') }

      it 'counts every item in scope, not just a date range', :aggregate_failures do
        glql = YAML.safe_load(data.dig('query', 'glql'))

        expect(panel(title).dig('visualization', 'type')).to eq('Glql')
        expect(data.dig('query', 'dateField')).to be_nil
        expect(glql).to include(
          'display' => 'stat',
          'mode' => 'analytics',
          'query' => "type = #{type}",
          'metrics' => 'totalCount'
        )
      end

      it 'shows compact counts so large numbers fit the tile' do
        glql = YAML.safe_load(data.dig('query', 'glql'))

        expect(glql['displayConfig']).to eq('compact' => true)
      end
    end
  end

  it 'keeps the legacy data sources for the panels not yet on GLQL' do
    legacy = panels.reject { |panel| panel.dig('visualization', 'type') == 'Glql' }

    expect(legacy.map { |panel| panel.dig('visualization', 'data', 'type') }.uniq)
      .to match_array(%w[namespace_metadata usage_count value_stream dora_metrics_by_project])
  end

  it 'hides the date range filter, because no panel reads it' do
    expect(dashboard.config.dig('filters', 'dateRange', 'enabled')).to be(false)
  end
end
