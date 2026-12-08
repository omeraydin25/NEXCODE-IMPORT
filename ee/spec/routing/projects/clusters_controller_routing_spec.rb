# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Projects::ClustersController, 'routing', feature_category: :deployment_management do
  before do
    allow(Project).to receive(:find_by_full_path).and_return(false)
    allow(Project).to receive(:find_by_full_path).with('gitlab/gitlabhq', any_args).and_return(true)
  end

  specify 'to #environments' do
    expect(get('/gitlab/gitlabhq/-/clusters/1/environments')).to route_to(
      'projects/clusters#environments', namespace_id: 'gitlab', project_id: 'gitlabhq', id: '1'
    )
  end
end
