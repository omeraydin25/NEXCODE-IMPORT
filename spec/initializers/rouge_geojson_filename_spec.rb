# frozen_string_literal: true

require 'fast_spec_helper'
require 'open3'
require 'rouge'

require_relative '../../config/initializers/rouge_geojson_filename'

RSpec.describe 'rouge_geojson_filename', feature_category: :source_code_management do
  let(:source) { '{"type":"FeatureCollection","features":[]}' }

  it 'guesses the JSON lexer for GeoJSON files' do
    expect(Rouge::Lexer.guess(filename: 'map.geojson', source: source)).to eq(Rouge::Lexers::JSON)
  end

  it 'still guesses the JSON lexer for JSON files' do
    expect(Rouge::Lexer.guess(filename: 'map.json', source: source)).to eq(Rouge::Lexers::JSON)
  end

  # Runs in a fresh Ruby process, because the initializer may already have patched Rouge in this one.
  it 'is still needed because unpatched Rouge guesses plaintext for GeoJSON files' do
    script = "require 'rouge'; print Rouge::Lexer.guess(filename: 'map.geojson', source: '{}').tag"
    output, _status = Open3.capture2e(RbConfig.ruby, '-e', script)

    expect(output).to eq('plaintext'),
      'Rouge guesses JSON for GeoJSON upstream; remove config/initializers/rouge_geojson_filename.rb'
  end
end
