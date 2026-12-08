# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Banzai::Filter::Concerns::ReferenceScoping, feature_category: :markdown do
  let(:filter_class) do
    Class.new(HTML::Pipeline::Filter) do
      prepend Banzai::Filter::Concerns::ReferenceScoping

      def call
        Gitlab::Organizations::Isolation.query_scoping_allowed?
      end
    end
  end

  it 'runs the filter with query scoping allowed' do
    expect(filter_class.call(Nokogiri::HTML5.fragment(''), project: nil)).to be(true)
  end

  it 'is in every filter that resolves references outside a reference filter' do
    Rails.autoloaders.main.eager_load_namespace(Banzai::Filter)

    resolving_filters = HTML::Pipeline::Filter.descendants.select do |filter|
      filter.name && filter < Banzai::Filter::Concerns::ReferenceResolving
    end

    unscoped = resolving_filters.reject do |filter|
      filter <= Banzai::Filter::References::ReferenceFilter || filter < described_class
    end

    expect(resolving_filters).to include(Banzai::Filter::ReferenceRedactorFilter, Banzai::Filter::CommitTrailersFilter)
    expect(unscoped).to be_empty
  end
end
