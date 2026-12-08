# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Analytics::AiAnalytics::TraversalPathFilter, feature_category: :value_stream_management do
  let_it_be(:group) { create(:group) }

  let(:filter_owner) do
    Class.new do
      include Analytics::AiAnalytics::TraversalPathFilter

      attr_reader :namespace

      def initialize(namespace)
        @namespace = namespace
      end

      public :traversal_path_filter
    end.new(group)
  end

  it 'selects rows by the organization-scoped traversal path of the namespace' do
    expect(filter_owner.traversal_path_filter.to_sql)
      .to eq("startsWith(traversal_path, '#{group.traversal_path(with_organization: true)}')")
  end
end
