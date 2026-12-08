# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'ArtifactDestroy', feature_category: :job_artifacts do
  include GraphqlHelpers

  let_it_be(:user) { create(:user) }

  let(:artifact) { create(:ci_job_artifact) }

  let(:mutation) do
    graphql_mutation(:artifact_destroy, { id: artifact.to_global_id.to_s }, 'errors')
  end

  before do
    artifact.job.project.add_maintainer(user)
  end

  it 'audits the deletion' do
    expect_next_instance_of(Ci::ArtifactDeletionAuditor, artifacts: [artifact], current_user: user) do |auditor|
      expect(auditor).to receive(:execute)
    end

    post_graphql_mutation(mutation, current_user: user)

    expect(graphql_data_at(:artifact_destroy, :errors)).to be_empty
  end

  it 'records a job_artifact_deleted audit event' do
    stub_licensed_features(audit_events: true)

    expect { post_graphql_mutation(mutation, current_user: user) }.to change { AuditEventReader.count }.by(1)
    expect(AuditEventReader.last.details[:event_name]).to eq('job_artifact_deleted')
  end

  context 'when the artifact cannot be destroyed' do
    before do
      allow_next_found_instance_of(Ci::JobArtifact) do |instance|
        allow(instance).to receive(:destroy).and_return(false)
        allow(instance).to receive_message_chain(:errors, :full_messages).and_return(['cannot be removed'])
      end
    end

    it 'does not audit' do
      expect(Ci::ArtifactDeletionAuditor).not_to receive(:new)

      post_graphql_mutation(mutation, current_user: user)
    end
  end
end
