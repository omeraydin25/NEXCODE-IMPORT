# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'MCP REST tool token boundaries match tool rule containers', feature_category: :ai_agents do
  let(:manager) { Mcp::Tools::Manager.new }

  # Tool name => reason the token boundary cannot match the tool rule containers.
  let(:known_gaps) do
    {
      'apply_suggestion' => 'the token is checked on the suggestion source and target projects through lambdas, ' \
        'which `container_arguments` resolves from `id` with a `record:` resolver'
    }
  end

  it 'resolves every token boundary parameter as a governed container argument' do
    offenders = governable_api_tools.filter_map do |name, tool|
      next if known_gaps.key?(name)

      problems = boundary_problems(tool)
      "#{name} (#{problems.join('; ')})" if problems.any?
    end

    expect(offenders).to be_empty,
      "these tools check the fine-grained token on a project or group that tool rules do not resolve: " \
        "#{offenders.join(', ')}. Name the parameter in `container_arguments` of the route's `mcp` settings, " \
        "or add the tool to known_gaps with the reason."
  end

  it 'lists as a known gap only tools whose boundary does not match' do
    stale = known_gaps.keys.filter_map do |name|
      tool = governable_api_tools[name]
      next "#{name} (not a governable REST tool)" unless tool

      "#{name} (its boundary now matches)" if boundary_problems(tool).empty?
    end

    expect(stale).to be_empty,
      "these known_gaps entries are stale, remove them: #{stale.join(', ')}"
  end

  # @note Routes behind an aggregator are not checked here: the aggregator maps its
  #   arguments to the route's in `transform_arguments`.
  def governable_api_tools
    manager.list_tools.select do |_name, tool|
      tool.is_a?(::Mcp::Tools::Base::ApiTool) && !tool.ungovernable?
    end
  end

  def boundary_problems(tool)
    authorization = tool.route.app.route_setting(:authorization)
    return [] unless authorization.is_a?(Hash)

    # `API::Helpers#boundaries_for_endpoint` evaluates a lambda per request, so it cannot be read here.
    lambda_boundary = [authorization, *authorization[:boundaries]].any? { |entry| entry[:boundary].respond_to?(:call) }
    return ['the token boundary is a lambda'] if lambda_boundary

    token_boundaries(authorization).filter_map do |type, param|
      param ||= default_boundary_param(tool, type)
      governed = Array(tool.container_arguments[type]) + Array(tool.container_arguments[:project_or_group])

      next if governed.map(&:to_s).include?(param.to_s)

      "the token is checked on #{type} param #{param} that tool rules do not resolve"
    end
  end

  def token_boundaries(authorization)
    entries = authorization[:boundaries] || [authorization.slice(:boundary_type, :boundary_param)]

    container_types = %i[project group]

    entries.filter_map do |entry|
      type = entry[:boundary_type]
      [type, entry[:boundary_param]] if container_types.include?(type)
    end
  end

  # @note Mirrors `API::Helpers#build_boundary`, which reads `params[:project_id] || params[:id]`.
  def default_boundary_param(tool, type)
    path_params = tool.route.path.scan(/:(\w+)/).flatten
    specific = "#{type}_id"

    path_params.include?(specific) ? specific : 'id'
  end
end
