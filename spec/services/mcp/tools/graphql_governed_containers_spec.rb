# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'MCP GraphQL services that govern by their tool lookup', feature_category: :mcp_server do
  let_it_be(:user) { create(:user) }

  it 'resolves governed containers for every governable service without NotImplementedError' do
    [Rails.root.join('app/services/mcp/tools'), Rails.root.join('ee/app/services/mcp/tools')]
      .select(&:exist?).each { |dir| Rails.autoloaders.main.eager_load_dir(dir) }

    services = Mcp::Tools::Base::GraphqlService.descendants.select(&:name).reject(&:ungovernable?)
    offenders = services.filter_map do |service_class|
      service = service_class.new(name: service_class.name)
      service.set_cred(current_user: user)
      service.governed_containers({}.with_indifferent_access)
      nil
    rescue NotImplementedError => e
      "#{service_class.name}: #{e.message}"
    end

    expect(offenders).to be_empty,
      "Define governed_containers on these tools, or mark the service ungovernable!: #{offenders}"
  end
end
