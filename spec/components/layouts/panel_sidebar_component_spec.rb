# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Layouts::PanelSidebarComponent, feature_category: :design_system do
  using RSpec::Parameterized::TableSyntax

  def render_sidebar(with_actions: false, **options)
    render_inline(described_class.new(label: 'Docs', storage_key: 'docs_sidebar', **options)) do |c|
      c.with_body { 'Sidebar content' }
      c.with_actions { 'Sidebar actions' } if with_actions
    end
  end

  it 'renders the sidebar as a nav labeled with the label, in the panel sidebar region' do
    render_sidebar

    expect(page).to have_css('.panel-sidebar > nav.js-panel-sidebar[aria-label="Docs"]')
  end

  it 'requires a label and a storage key' do
    expect { described_class.new }.to raise_error(ArgumentError, /missing keywords: :label, :storage_key/)
  end

  it 'renders the body in a scrollable region' do
    render_sidebar

    expect(page).to have_css('.js-panel-sidebar-body.gl-overflow-y-auto', text: 'Sidebar content')
  end

  it 'renders the close button' do
    render_sidebar

    expect(page).to have_css('.js-panel-sidebar .js-panel-sidebar-close[aria-label="Close sidebar"]')
  end

  it 'renders the actions next to the close button' do
    render_sidebar(with_actions: true)

    expect(page).to have_css('.js-panel-sidebar-close + [data-testid="panel-sidebar-actions"]', text: 'Sidebar actions')
  end

  it 'renders an empty actions region without actions' do
    render_sidebar

    expect(page).to have_css('[data-testid="panel-sidebar-actions"]', text: '', exact_text: true)
  end

  it 'renders the portal target for Vue pages before the actions' do
    render_sidebar(with_actions: true)

    expect(page).to have_css(
      '[data-testid="panel-sidebar-actions"] > .js-panel-sidebar-actions-portal-target:first-child'
    )
  end

  it 'does not render a title by default' do
    render_sidebar

    expect(page).to have_no_css('[data-testid="panel-sidebar-title"]')
  end

  it 'renders a title as a heading between the close button and the actions' do
    render_sidebar(title: 'Documentation')

    expect(page).to have_css('.js-panel-sidebar-close + h2[data-testid="panel-sidebar-title"]', text: 'Documentation')
    expect(page).to have_css('[data-testid="panel-sidebar-title"] + [data-testid="panel-sidebar-actions"]')
  end

  it 'passes the cookie names to the toggle and the resizer' do
    render_sidebar

    expect(page).to have_css('.js-panel-sidebar[data-open-storage-key="docs_sidebar_open"]')
    expect(page).to have_css('.js-panel-sidebar-resizer[data-storage-key="docs_sidebar_width"]')
  end

  it 'makes the sidebar resizable at the default width' do
    render_sidebar

    expect(page).to have_css('.js-panel-sidebar[style="--panel-sidebar-width: 290px"]')
    expect(page).to have_css(
      '.js-panel-sidebar-resizer[data-width="290"][data-default-width="290"][data-min-width="200"]' \
        '[data-max-width="600"]'
    )
  end

  context 'with a remembered width' do
    where(:cookie, :width) do
      '300' | 300
      '100' | 200
      '900' | 600
      'abc' | 290
    end

    with_them do
      it 'renders the sidebar at the remembered width, within the limits' do
        vc_test_controller.request.cookies['docs_sidebar_width'] = cookie

        render_sidebar

        expect(page).to have_css(".js-panel-sidebar[style=\"--panel-sidebar-width: #{width}px\"]")
        expect(page).to have_css(".js-panel-sidebar-resizer[data-width=\"#{width}\"]")
      end
    end
  end

  context 'with a minimum width' do
    it 'passes it to the resizer and keeps a remembered width above it' do
      vc_test_controller.request.cookies['docs_sidebar_width'] = '220'

      render_sidebar(min_width: 256)

      expect(page).to have_css('.js-panel-sidebar[style="--panel-sidebar-width: 256px"]')
      expect(page).to have_css('.js-panel-sidebar-resizer[data-width="256"][data-min-width="256"]')
    end
  end
end
