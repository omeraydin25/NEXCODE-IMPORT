# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'gitlab:artifact_registry:reanchor_billing_anchor', :silence_stdout,
  feature_category: :artifact_registry do
  let!(:organization) { create(:organization) }
  let!(:admin) { create(:admin) }
  let(:service) { instance_double(ArtifactRegistry::ReanchorBillingAnchorService) }

  before do
    Rake.application.rake_require 'tasks/gitlab/artifact_registry'
  end

  def run_task(organization_id, admin_user_id)
    run_rake_task('gitlab:artifact_registry:reanchor_billing_anchor', organization_id, admin_user_id)
  end

  context 'with an organization and an administrator', :enable_admin_mode do
    before do
      allow(ArtifactRegistry::ReanchorBillingAnchorService).to receive(:new).and_return(service)
    end

    it 'runs the service for that organization as that administrator and prints its message', :aggregate_failures do
      allow(service).to receive(:execute).and_return(ServiceResponse.success(message: 'Billing anchor re-anchored.'))

      expect { run_task(organization.id, admin.id) }.to output(/Billing anchor re-anchored\./).to_stdout
      expect(ArtifactRegistry::ReanchorBillingAnchorService).to have_received(:new).once.with(
        organization: organization,
        current_user: admin,
        service_credential: instance_of(ArtifactRegistry::ServiceCredential)
      )
      expect(service).to have_received(:execute).once
    end

    it 'fails with the service message when the service refuses' do
      allow(service).to receive(:execute).and_return(
        ServiceResponse.error(message: 'Organization has more than one top-level group.',
          reason: :multiple_billing_anchors)
      )

      expect { run_task(organization.id, admin.id) }
        .to raise_error(/Organization has more than one top-level group\./)
    end
  end

  shared_examples 'a refusal before the service runs' do
    it 'raises ArgumentError and does not run the service' do
      expect(ArtifactRegistry::ReanchorBillingAnchorService).not_to receive(:new)

      expect { run_task(organization_id, admin_user_id) }.to raise_error(ArgumentError, message)
    end
  end

  context 'when the organization ID is blank' do
    let(:organization_id) { '' }
    let(:admin_user_id) { admin.id }
    let(:message) { 'Organization ID is required' }

    it_behaves_like 'a refusal before the service runs'
  end

  context 'when the organization does not exist' do
    let(:organization_id) { non_existing_record_id }
    let(:admin_user_id) { admin.id }
    let(:message) { "Organization #{organization_id} does not exist" }

    it_behaves_like 'a refusal before the service runs'
  end

  context 'when the user ID is blank' do
    let(:organization_id) { organization.id }
    let(:admin_user_id) { '' }
    let(:message) { 'Administrator user ID is required' }

    it_behaves_like 'a refusal before the service runs'
  end

  context 'when the user does not exist' do
    let(:organization_id) { organization.id }
    let(:admin_user_id) { non_existing_record_id }
    let(:message) { "User #{admin_user_id} does not exist" }

    it_behaves_like 'a refusal before the service runs'
  end

  context 'when the user is not an administrator' do
    let(:organization_id) { organization.id }
    let(:admin_user_id) { create(:user).id }
    let(:message) { "User #{admin_user_id} is not an administrator" }

    it_behaves_like 'a refusal before the service runs'
  end
end
