# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Mcp::Tools::Jobs::SavePipelineJobService, feature_category: :mcp_server do
  let_it_be(:user) { create(:user) }
  let_it_be(:access_token) { create(:personal_access_token, user: user, scopes: [:mcp]) }
  let_it_be(:project) { create(:project, developers: [user]) }
  let_it_be(:pipeline) { create(:ci_pipeline, project: project) }
  let_it_be(:environment) { create(:environment, project: project, name: 'production') }
  let_it_be_with_reload(:protected_environment) do
    create(:protected_environment, :maintainers_can_deploy, project: project, name: environment.name)
  end

  let(:job) { create(:ci_build, :playable, pipeline: pipeline, environment: environment.name) }
  let(:service) { described_class.new(name: 'save_pipeline_job') }

  subject(:execute_service) do
    service.execute(params: { arguments: { project_id: project.full_path, job_id: job.id } })
  end

  before do
    stub_licensed_features(protected_environments: true)
    service.set_cred(current_user: user, access_token: access_token)
  end

  it 'refuses a developer who cannot deploy to the protected environment #security', :aggregate_failures do
    expect(execute_service[:isError]).to be(true)
    expect(Mcp::Tools::Base::Response.error_reason(execute_service)).to eq(:unauthorized)
    expect(job.reload).to be_manual
  end

  context 'when the developer is explicitly allowed to deploy' do
    before do
      protected_environment.deploy_access_levels.create!(user: user)
    end

    it 'plays the job', :aggregate_failures do
      expect(execute_service[:isError]).to be(false)
      expect(job.reload).to be_pending
    end
  end
end
