# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::DuoWorkflows::ToolCallTargetResolver, feature_category: :duo_agent_platform do
  let_it_be(:group) { create(:group) }
  let_it_be(:project) { create(:project, group: group) }

  subject(:resolver) { described_class.new }

  it 'reads the Duo Workflow Service argument names', :aggregate_failures do
    expect(resolver.containers('project_id' => project.id)).to eq([project])
    expect(resolver.containers('group_id' => group.full_path)).to eq([group])
    expect(resolver.containers('url' => Gitlab::Routing.url_helpers.project_url(project))).to eq([project])
  end

  it 'reads group and merge request URLs', :aggregate_failures do
    url_helpers = Gitlab::Routing.url_helpers

    expect(resolver.containers('url' => url_helpers.group_url(group))).to eq([group])
    expect(resolver.containers('url' => url_helpers.project_merge_request_url(project, non_existing_record_iid)))
      .to eq([project])
  end

  it 'refuses a list in any target argument', :aggregate_failures do
    expect { resolver.containers('project_id' => [project.id]) }.to raise_error(ArgumentError)
    expect { resolver.containers('group_id' => [group.full_path]) }.to raise_error(ArgumentError)
    expect { resolver.containers('url' => [Gitlab::Routing.url_helpers.project_url(project)]) }
      .to raise_error(ArgumentError)
  end

  it 'finds nothing in arguments that name no container' do
    expect(resolver.containers('title' => 'A')).to be_empty
  end
end
