# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Creating a Merge Request from a Security::Finding', feature_category: :vulnerability_management do
  include_context 'with dependency scanning security report findings'
  include GraphqlHelpers

  let_it_be(:current_user) { create(:user) }

  let_it_be(:scan) do
    create(
      :security_scan,
      :latest_successful,
      scan_type: :dependency_scanning,
      pipeline: pipeline,
      build: artifact.job
    )
  end

  let_it_be(:security_finding) do
    create(
      :security_finding,
      severity: report_finding.severity,
      uuid: report_finding.uuid,
      scan: scan
    )
  end

  let_it_be_with_reload(:vulnerability_finding) do
    create(
      :vulnerabilities_finding_with_remediation, :with_remediation, :identifier, :detected,
      uuid: report_finding.uuid,
      project: project,
      report_type: :dependency_scanning,
      summary: 'Test remediation',
      raw_metadata: report_finding.raw_metadata,
      pipeline: pipeline
    )
  end

  let(:mutation_name) { :security_finding_create_merge_request }
  let(:mutation) { graphql_mutation(mutation_name, uuid: security_finding.uuid) }

  before do
    stub_licensed_features(custom_roles: true, security_dashboard: true)
  end

  context 'when the user does not have permission' do
    it_behaves_like 'a mutation that returns a top-level access error'

    it 'does not create a merge request' do
      expect do
        post_graphql_mutation(mutation, current_user: current_user)
      end.not_to change { security_finding.project.merge_requests.count }
    end
  end

  context 'when the user has permission' do
    before do
      allow_next_instance_of(Commits::CommitPatchService) do |service|
        allow(service).to receive(:execute).and_return({ status: :success })
      end

      security_finding.project.add_maintainer(current_user)
    end

    context 'with valid parameters' do
      it 'returns a successful response' do
        post_graphql_mutation(mutation, current_user: current_user)

        expect(response).to have_gitlab_http_status(:success)
        expect(graphql_mutation_response(mutation_name)['errors']).to be_empty
      end

      it 'creates a new merge request' do
        expect do
          post_graphql_mutation(mutation, current_user: current_user)
        end.to change { project.merge_requests.count }.by(1)
      end
    end

    context 'when security_dashboard is disabled' do
      before do
        stub_licensed_features(security_dashboard: false)
      end

      it_behaves_like 'a mutation that returns top-level errors', errors: [
        [
          "The resource that you are attempting to access does not exist or",
          "you don't have permission to perform this action"
        ].join(" ")
      ]
    end
  end

  context 'when the user is a member of a custom role with permission' do
    let_it_be(:group) { project.group }
    let_it_be(:role) { create(:member_role, :guest, :admin_merge_request, :admin_vulnerability, namespace: group) }
    let_it_be(:membership) { create(:group_member, :guest, user: current_user, source: group, member_role: role) }

    before do
      allow_next_instance_of(Commits::CommitPatchService) do |service|
        allow(service).to receive(:execute).and_return({ status: :success })
      end
    end

    it 'returns a successful response' do
      post_graphql_mutation(mutation, current_user: current_user)

      expect(response).to have_gitlab_http_status(:success)
      mutation_response = graphql_mutation_response(mutation_name)
      expect(mutation_response).to be_present
      expect(mutation_response['errors']).to be_empty
    end
  end

  describe 'fine-grained token authorization' do
    let_it_be(:user) { create(:user, maintainer_of: project) }

    let(:boundary_object) { project }
    let(:input_without_path) { { uuid: security_finding.uuid } }

    before do
      allow_next_instance_of(Commits::CommitPatchService) do |service|
        allow(service).to receive(:execute).and_return({ status: :success })
      end
    end

    def observed_state
      project.merge_requests.count
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL', :create_vulnerability_merge_request_link do
      let(:authz_mutation) do
        graphql_mutation(mutation_name, input_without_path.merge(project_path: boundary_object.full_path), 'errors')
      end

      let(:request) { post_graphql_mutation(authz_mutation, token: { personal_access_token: pat }) }
    end

    it_behaves_like 'a security finding mutation with an optional project path',
      :create_vulnerability_merge_request_link
  end
end
