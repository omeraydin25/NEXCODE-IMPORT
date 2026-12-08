# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'EE-specific GitLab Markdown', :aggregate_failures, feature_category: :markdown do
  include Capybara::Node::Matchers
  include MarkupHelper
  include MarkdownMatchers

  let(:feat) { ::EE::MarkdownFeature.new(Rails.root.join('ee/spec/fixtures/markdown.md.erb')) }

  def doc(markup = html)
    @doc ||= Nokogiri::HTML::DocumentFragment.parse(markup)
  end

  before do
    stub_licensed_features(epics: true)

    # `markdown` helper expects a `@project` and `@group` variable
    @project = feat.project
    @group = feat.group
  end

  context 'with default pipeline' do
    let(:html) { markdown(feat.raw_markdown) }

    it 'includes custom filters' do
      aggregate_failures 'all reference filters' do
        expect(doc).to reference_epics
      end
    end
  end
end
