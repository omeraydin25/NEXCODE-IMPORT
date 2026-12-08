# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Work items REST API granular token boundaries', feature_category: :portfolio_management do
  let(:work_item_routes) do
    API::API.routes.select { |route| route.path.match?(%r{\A/api/:version/(projects|groups|namespaces)/:id/-/work_items}) }
  end

  let(:container_routes) do
    work_item_routes.reject { |route| route.path.start_with?('/api/:version/namespaces/') }
  end

  let(:namespace_routes) do
    work_item_routes.select { |route| route.path.start_with?('/api/:version/namespaces/') }
  end

  def describe_route(route)
    "#{route.request_method} #{route.path}"
  end

  # build_boundary falls back to params[:project_id] or params[:group_id] before params[:id], so without
  # boundary_param a token bound to the container sent in the query string passes the check.
  it 'checks the /projects/:id and /groups/:id routes against the container in the path', :aggregate_failures do
    routes_without_path_boundary = container_routes.reject do |route|
      route.settings.dig(:authorization, :boundary_param) == :id
    end

    expect(container_routes).to be_present
    expect(routes_without_path_boundary.map { |route| describe_route(route) }).to be_empty
  end

  it 'checks the /namespaces/:id routes against the namespace in the path', :aggregate_failures do
    routes_without_path_boundary = namespace_routes.reject do |route|
      route.settings.dig(:authorization, :boundary).respond_to?(:call)
    end

    expect(namespace_routes).to be_present
    expect(routes_without_path_boundary.map { |route| describe_route(route) }).to be_empty
  end
end
