# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'MCP GraphQL tools that infer the root field', feature_category: :mcp_server do
  def exclusive_pair?(fields)
    conditional = %w[include skip]
    conditions = fields.map do |field|
      directive = field.directives.find { |d| conditional.include?(d.name) }
      condition = directive&.arguments&.find { |a| a.name == 'if' }&.value

      [directive&.name, condition.respond_to?(:name) ? condition.name : nil]
    end

    fields.size == 2 && conditions.map { |name, _| name.to_s }.sort == conditional &&
      conditions.map(&:last).uniq.size == 1 && conditions.first.last.present?
  end

  def several_roots?(operation)
    roots = GraphQL.parse(operation).definitions
      .grep(GraphQL::Language::Nodes::OperationDefinition).first.selections

    !(roots.one? || exclusive_pair?(roots))
  end

  def operations_in_constants(tool)
    tool.ancestors.take_while { |mod| mod != Mcp::Tools::Base::GraphqlTool }.flat_map do |mod|
      mod.constants(false).flat_map do |name|
        value = mod.const_get(name, false)
        if value.is_a?(Hash)
          value = value.values.filter_map { |config| config[:graphql_operation] if config.is_a?(Hash) }
        end

        Array(value).grep(String).select { |text| text.match?(/^(query|mutation)\b/) }
      end
    end
  end

  it 'sets operation_name when a query can return more than one root field' do
    [Rails.root.join('app/services/mcp/tools'), Rails.root.join('ee/app/services/mcp/tools')]
      .select(&:exist?).each { |dir| Rails.autoloaders.main.eager_load_dir(dir) }

    offenders = Mcp::Tools::Base::GraphqlTool.descendants.flat_map do |tool|
      next [] if tool.instance_method(:operation_name).owner != Mcp::Tools::Base::GraphqlTool

      if tool.instance_method(:graphql_operation).owner != Mcp::Tools::Base::GraphqlTool
        operations = operations_in_constants(tool)
        next ["#{tool.name} (no operations in constants)"] if operations.empty?

        next operations.filter_map.with_index do |operation, index|
          "#{tool.name} operation #{index}" if several_roots?(operation)
        end
      end

      tool.available_versions.filter_map do |version|
        next if tool.version_metadata(version)[:operation_name]

        operation = tool.version_metadata(version)[:graphql_operation]
        operation = operation.call if operation.respond_to?(:call)
        next "#{tool.name} #{version} (operation not in metadata)" unless operation

        "#{tool.name} #{version}" if several_roots?(operation)
      end
    end

    expect(offenders).to be_empty,
      "These tools can return several root fields; set operation_name: #{offenders}"
  end
end
