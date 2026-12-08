# frozen_string_literal: true

# Generic assertions for any dashboard rendered under
# `/explore/analytics_dashboards/:slug`. Callers must define `dashboard_title`
# and `panel_titles` (an Array of String panel titles).
RSpec.shared_examples 'a rendered analytics dashboard' do |date_range_filter: true|
  it 'renders the dashboard title' do
    expect(page).to have_content dashboard_title
  end

  it 'renders a panel for each entry in the dashboard config', :aggregate_failures do
    panel_titles.each do |title|
      expect(page).to have_content title
    end
  end

  it 'renders the scope filter' do
    within_testid('dashboard-filters') do
      expect(page).to have_content s_('AnalyticsDashboards|Scope')
    end
  end

  it 'renders the date range filter', if: date_range_filter do
    within_testid('dashboard-filters') do
      expect(page).to have_content s_('AnalyticsDashboards|Date range')
    end
  end
end
