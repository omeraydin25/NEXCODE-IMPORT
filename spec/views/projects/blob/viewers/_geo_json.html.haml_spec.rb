# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'projects/blob/viewers/_geo_json.html.haml', feature_category: :source_code_management do
  include FakeBlobHelpers

  let(:project) { build_stubbed(:project) }
  let(:data) { '{"type":"FeatureCollection","features":[]}' }
  let(:blob) { fake_blob(path: 'map.geojson', data: data) }
  let(:viewer) { BlobViewer::GeoJson.new(blob) }

  before do
    allow(project.repository).to receive(:gitattribute).and_return(nil)
    assign(:project, project)
    allow(view).to receive(:blob_raw_path).and_return('/raw/map.geojson')
  end

  def render_partial
    render partial: 'projects/blob/viewers/geo_json', locals: { viewer: viewer }
  end

  it 'renders the source', :aggregate_failures do
    render_partial

    expect(view).to render_template('projects/blob/viewers/_text')
    expect(rendered).to have_css('#blob-content .highlight')
    expect(rendered).to include('FeatureCollection')
  end

  context 'when the blob is stored in LFS' do
    let(:blob) { fake_blob(path: 'map.geojson', data: 'version https://git-lfs.github.com/spec/v1', lfs: true) }

    before do
      allow(project).to receive(:lfs_enabled?).and_return(true)
    end

    it 'shows the render error instead of the pointer file', :aggregate_failures do
      render_partial

      expect(view).to render_template('projects/blob/_render_error')
      expect(rendered).to have_text('it is stored in LFS')
      expect(rendered).not_to include('git-lfs.github.com')
    end
  end

  context 'when the blob is larger than the text viewer limit' do
    let(:blob) { fake_blob(path: 'map.geojson', size: BlobViewer::Text.size_limit + 1.megabyte) }

    it 'shows the render error without rendering the source', :aggregate_failures do
      render_partial

      expect(view).to render_template('projects/blob/_render_error')
      expect(view).not_to render_template('projects/blob/viewers/_text')
    end
  end
end
