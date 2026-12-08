# frozen_string_literal: true

require 'fast_spec_helper'
require 'click_house/client'

RSpec.describe Gitlab::Analytics::Aggregation::ExpressionHelpers, feature_category: :value_stream_management do
  let(:helpers) { Object.new.extend(described_class) }

  def rendered(node)
    node.to_sql(ClickHouse::Client::ArelEngine.new)
  end

  describe '#sql' do
    it 'builds an SQL literal' do
      expect(helpers.sql('status')).to be_a(Arel::Nodes::SqlLiteral).and eq('status')
    end
  end

  describe '#in_condition' do
    it 'renders an IN condition with quoted strings' do
      condition = helpers.in_condition('status', %w[success failed])

      expect(rendered(condition)).to eq("status IN ('success', 'failed')")
    end

    it 'renders integers unquoted' do
      condition = helpers.in_condition('status', [1, 2])

      expect(rendered(condition)).to eq('status IN (1, 2)')
    end

    it 'accepts an SQL expression as the column' do
      condition = helpers.in_condition(helpers.sql("nullIf(name, '')"), %w[a])

      expect(rendered(condition)).to eq("nullIf(name, '') IN ('a')")
    end

    it 'matches no rows for an empty list' do
      expect(rendered(helpers.in_condition('status', []))).to eq('FALSE')
    end

    it 'matches no rows when there is no value' do
      expect(rendered(helpers.in_condition('status', nil))).to eq('FALSE')
    end
  end

  describe '#func' do
    it 'renders a function call with its arguments' do
      condition = helpers.in_condition('status', [1, 2])
      function = helpers.func('if', [condition, helpers.quote('done'), helpers.quote(nil)])

      expect(rendered(function)).to eq("if(status IN (1, 2), 'done', NULL)")
    end
  end

  describe '#quote' do
    it 'escapes quotes and backslashes in strings' do
      expect(rendered(helpers.quote("a\\b'c"))).to eq("'a\\\\b''c'")
    end

    it 'renders nil as NULL' do
      expect(rendered(helpers.quote(nil))).to eq('NULL')
    end
  end
end
