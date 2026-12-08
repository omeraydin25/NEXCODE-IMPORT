# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'GitLab Duo and SDLC trends system dashboard', feature_category: :duo_agent_platform do
  let(:config) { Analytics::CustomDashboards::SystemDashboardsLoader.find_by_slug('duo_and_sdlc_trends').config }

  describe 'the GitLab Duo Agent Platform flow usage panel' do
    let(:panel) { config['panels'].find { |p| p['title'] == 'GitLab Duo Agent Platform flow usage' } }
    let(:data) { panel.dig('visualization', 'data') }

    it 'is a GLQL panel that takes the date range through its date field' do
      expect(panel.dig('visualization', 'type')).to eq('Glql')
      expect(data.dig('query', 'dateField')).to eq('created')
      expect(data.dig('query', 'glql')).not_to include('%{')
    end

    it 'reads the session metrics of each flow' do
      glql = YAML.safe_load(data.dig('query', 'glql'))

      expect(glql).to include(
        'mode' => 'analytics',
        'query' => 'type = AgentPlatformSession',
        'dimensions' => 'flowType as "Flow"'
      )
      expect(glql['metrics']).to include('totalCount', 'durationQuantile(0.5)', 'usersCount', 'completionRate')
    end
  end

  describe 'the GitLab Duo Code Review usage by user panel' do
    let(:panel) { config['panels'].find { |p| p['title'] == 'GitLab Duo Code Review usage by user' } }
    let(:data) { panel.dig('visualization', 'data') }
    let(:glql) { YAML.safe_load(data.dig('query', 'glql')) }

    # The dashboard's date range filter is disabled, so the panel sets its own window.
    it 'is a GLQL panel over the last 30 days that takes the range through its date field' do
      expect(panel.dig('visualization', 'type')).to eq('Glql')
      expect(data['query']).to include('dateField' => 'timestamp', 'dateRange' => '30d')
      expect(data.dig('query', 'glql')).not_to include('%{')
    end

    it 'counts review requests and reactions to review comments per user' do
      expect(glql).to include(
        'mode' => 'analytics', 'dimensions' => 'user', 'sort' => 'Requested desc, user asc', 'limit' => 6
      )
      expect(glql['query']).to include(
        'request_review_duo_code_review_on_mr_by_author',
        'react_thumbs_up_on_duo_code_review_comment',
        'react_thumbs_down_on_duo_code_review_comment'
      )
      expect(glql['metrics']).to include(
        'totalCount(event="request_review_duo_code_review_on_mr_by_author") as "Requested"',
        'as "Reactions"'
      )
    end
  end

  describe 'the GitLab Duo usage by user panel' do
    let(:panel) { config['panels'].find { |p| p['title'] == 'GitLab Duo usage by user' } }
    let(:data) { panel.dig('visualization', 'data') }

    # The dashboard's date range filter is disabled, so the panel sets its own window.
    it 'is a GLQL panel over the last 30 days that takes the range through its date field' do
      expect(panel.dig('visualization', 'type')).to eq('Glql')
      expect(data['query']).to include('dateField' => 'timestamp', 'dateRange' => '30d')
      expect(data.dig('query', 'glql')).not_to include('%{')
    end

    it 'counts the AI usage events of each user' do
      glql = YAML.safe_load(data.dig('query', 'glql'))

      expect(glql).to include(
        'mode' => 'analytics',
        'query' => 'type = AiUsageEvent',
        'dimensions' => 'user',
        'sort' => 'totalCount desc, user asc',
        'limit' => 6
      )
      expect(glql['metrics']).to eq('totalCount as "Total events"')
    end
  end

  describe 'the GitLab Duo Root Cause Analysis usage by user panel' do
    let(:panel) { config['panels'].find { |p| p['title'] == 'GitLab Duo Root Cause Analysis usage by user' } }
    let(:data) { panel.dig('visualization', 'data') }

    # The dashboard's date range filter is disabled, so the panel sets its own window.
    it 'is a GLQL panel over the last 30 days that takes the range through its date field' do
      expect(panel.dig('visualization', 'type')).to eq('Glql')
      expect(data['query']).to include('dateField' => 'timestamp', 'dateRange' => '30d')
      expect(data.dig('query', 'glql')).not_to include('%{')
    end

    it 'counts the troubleshoot_job events of each user' do
      glql = YAML.safe_load(data.dig('query', 'glql'))

      expect(glql).to include(
        'mode' => 'analytics',
        'query' => 'type = AiUsageEvent and event = "troubleshoot_job"',
        'dimensions' => 'user',
        'sort' => 'totalCount desc, user asc',
        'limit' => 6
      )
      expect(glql['metrics']).to eq('totalCount as "Usage"')
    end
  end

  describe 'the GitLab Duo Code Suggestions acceptance by language panel' do
    let(:panel) { config['panels'].find { |p| p['title'] == 'GitLab Duo Code Suggestions acceptance by language' } }
    let(:data) { panel.dig('visualization', 'data') }

    # The dashboard's date range filter is disabled, so the panel sets its own window.
    it 'is a GLQL panel over the last 30 days that takes the range through its date field' do
      expect(panel.dig('visualization', 'type')).to eq('Glql')
      expect(data['query']).to include('dateField' => 'timestamp', 'dateRange' => '30d')
      expect(data.dig('query', 'glql')).not_to include('%{')
    end

    it 'names the 30-day window in the panel subtitle' do
      expect(panel.dig('visualization', 'options', 'subtitle')).to eq('Last 30 days')
    end

    it 'charts the accepted suggestions of each language' do
      glql = YAML.safe_load(data.dig('query', 'glql'))

      expect(glql).to include(
        'display' => 'barChart',
        'mode' => 'analytics',
        'query' => 'type = CodeSuggestion and language != ""',
        'dimensions' => 'language',
        'sort' => 'acceptedCount asc, language desc'
      )
      expect(glql['metrics']).to eq('acceptedCount as "Suggestions accepted"')
    end
  end

  describe 'the GitLab Duo Code Suggestions usage by user panel' do
    let(:panel) { config['panels'].find { |p| p['title'] == 'GitLab Duo Code Suggestions usage by user' } }
    let(:data) { panel.dig('visualization', 'data') }

    # The dashboard's date range filter is disabled, so the panel sets its own window.
    it 'is a GLQL panel over the last 30 days that takes the range through its date field' do
      expect(panel.dig('visualization', 'type')).to eq('Glql')
      expect(data['query']).to include('dateField' => 'timestamp', 'dateRange' => '30d')
      expect(data.dig('query', 'glql')).not_to include('%{')
    end

    it 'reads the shown, accepted and acceptance rate of each user' do
      glql = YAML.safe_load(data.dig('query', 'glql'))

      expect(glql).to include(
        'mode' => 'analytics',
        'query' => 'type = CodeSuggestion',
        'dimensions' => 'user',
        'sort' => 'shownCount desc, user asc',
        'limit' => 6
      )
      expect(glql['metrics']).to eq(
        'shownCount as "Suggestions shown", acceptedCount as "Suggestions accepted", ' \
          'acceptanceRate as "Acceptance rate"'
      )
    end
  end

  describe 'the Flows usage by user panel' do
    let(:panel) { config['panels'].find { |p| p['title'] == 'Flows usage by user' } }
    let(:data) { panel.dig('visualization', 'data') }

    # The dashboard's date range filter is disabled, so the panel sets its own window.
    it 'is a GLQL panel over the last 30 days that takes the range through its date field' do
      expect(panel.dig('visualization', 'type')).to eq('Glql')
      expect(data['query']).to include('dateField' => 'created', 'dateRange' => '30d')
      expect(data.dig('query', 'glql')).not_to include('%{')
    end

    it 'names the 30-day window in the panel subtitle' do
      expect(panel.dig('visualization', 'options', 'subtitle')).to eq('Last 30 days')
    end

    it 'counts the sessions of each user and flow' do
      glql = YAML.safe_load(data.dig('query', 'glql'))

      expect(glql).to include(
        'mode' => 'analytics',
        'query' => 'type = AgentPlatformSession',
        'dimensions' => 'user, flowType as "Flow name"',
        'sort' => 'totalCount desc, user asc, flowType asc',
        'limit' => 6
      )
      expect(glql['metrics']).to eq('totalCount as "Number of times triggered"')
    end
  end

  describe 'the GitLab Duo Code Suggestions acceptance by IDE panel' do
    let(:panel) { config['panels'].find { |p| p['title'] == 'GitLab Duo Code Suggestions acceptance by IDE' } }
    let(:data) { panel.dig('visualization', 'data') }

    # The dashboard's date range filter is disabled, so the panel sets its own window.
    it 'is a GLQL panel over the last 30 days that takes the range through its date field' do
      expect(panel.dig('visualization', 'type')).to eq('Glql')
      expect(data['query']).to include('dateField' => 'timestamp', 'dateRange' => '30d')

      expect(panel.dig('visualization', 'options', 'subtitle')).to eq('Last 30 days')
      expect(data.dig('query', 'glql')).not_to include('%{')
    end

    it 'charts the accepted suggestions of each IDE' do
      glql = YAML.safe_load(data.dig('query', 'glql'))

      expect(glql).to include(
        'display' => 'barChart',
        'mode' => 'analytics',
        'query' => 'type = CodeSuggestion and ideName != ""',
        'dimensions' => 'ideName as "IDE name"',
        'sort' => 'acceptedCount asc, ideName desc'
      )
      expect(glql['metrics']).to eq('acceptedCount as "Suggestions accepted"')
    end
  end

  describe 'the GitLab Duo Code Review requests by role panel' do
    let(:panel) { config['panels'].find { |p| p['title'] == 'GitLab Duo Code Review requests by role' } }
    let(:data) { panel.dig('visualization', 'data') }

    # The dashboard's date range filter is disabled, so the panel sets its own window.
    it 'is a GLQL panel over the last 180 days that takes the range through its date field' do
      expect(panel.dig('visualization', 'type')).to eq('Glql')
      expect(data['query']).to include('dateField' => 'timestamp', 'dateRange' => '180d')
      expect(panel.dig('visualization', 'options', 'subtitle')).to eq('Last 180 days')
      expect(data.dig('query', 'glql')).not_to include('%{')
    end

    it 'counts review requests by authors and non-authors per month' do
      glql = YAML.safe_load(data.dig('query', 'glql'))

      expect(glql).to include(
        'display' => 'columnChart',
        'mode' => 'analytics',
        'dimensions' => 'timestamp(monthly) as "Month"',
        'sort' => 'timestamp asc',
        'displayConfig' => { 'stacked' => true }
      )
      expect(glql['metrics']).to include(
        'totalCount(event="request_review_duo_code_review_on_mr_by_author") as "Requests by authors"',
        'totalCount(event="request_review_duo_code_review_on_mr_by_non_author") as "Requests by non-authors"'
      )
    end
  end

  describe 'the Pipelines using GitLab Duo Agent Platform over time panel' do
    let(:panel) { config['panels'].find { |p| p['title'] == 'Pipelines using GitLab Duo Agent Platform over time' } }
    let(:data) { panel.dig('visualization', 'data') }

    # The dashboard's date range filter is disabled, so the panel sets its own window.
    it 'is a GLQL panel over the last 180 days that takes the range through its date field' do
      expect(panel.dig('visualization', 'type')).to eq('Glql')
      expect(data['query']).to include('dateField' => 'started', 'dateRange' => '180d')
      expect(data.dig('query', 'glql')).not_to include('%{')
    end

    it 'names the 180-day window in the panel subtitle' do
      expect(panel.dig('visualization', 'options', 'subtitle')).to eq('Last 180 days')
    end

    it 'charts the Agent Platform pipelines and all completed pipelines of each month' do
      glql = YAML.safe_load(data.dig('query', 'glql'))

      expect(glql).to include(
        'display' => 'lineChart',
        'mode' => 'analytics',
        'query' => 'type = Pipeline and status in ("success", "failed", "canceled", "skipped")',
        'dimensions' => 'started(monthly) as "Month"',
        'sort' => 'started asc'
      )
      expect(glql['metrics']).to eq(
        'totalCount(source="duo_workflow") as "With Agent Platform", totalCount as "All pipelines"'
      )
    end
  end
end
