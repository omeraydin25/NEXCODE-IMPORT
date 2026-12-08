# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Access token rotation audit events', feature_category: :system_access do
  shared_examples 'audits the rotation' do
    # Personal access tokens reuse the event with an "Attempted to" message, like
    # personal_access_token_created and _revoked. Group and project access tokens
    # have a separate *_failed event, like *_access_token_creation_failed.
    let(:failure_event_name) do
      next event_name if event_name == 'personal_access_token_rotated'

      event_name.sub(/_rotated\z/, '_rotation_failed')
    end

    it 'records an audit event with the old and new token IDs' do
      allow(::Gitlab::Audit::Auditor).to receive(:audit).and_call_original

      expect(::Gitlab::Audit::Auditor).to receive(:audit).with(
        hash_including(
          name: event_name,
          author: current_user,
          scope: expected_scope,
          target_details: token.user.name,
          additional_details: hash_including(revoked_token_id: token.id, token_name: token.name)
        )
      ) do |context|
        new_token = response_token(context)

        token_type = event_name.delete_suffix('_rotated').humanize(capitalize: false)

        expect(context[:message]).to eq("Rotated #{token_type}: " \
          "revoked token with id #{token.id}, created token with id #{new_token.id}")
        expect(context[:additional_details]).to include(created_token_id: new_token.id, scopes: new_token.scopes)
      end

      expect(response).to be_success
    end

    it 'saves the audit event' do
      # User-scoped events are only saved with an instance-level audit license
      stub_licensed_features(audit_events: true, admin_audit_log: true)

      response

      expect(AuditEventReader.last.details[:event_name]).to eq(event_name)
    end

    context 'when the rotation fails' do
      before do
        token.revoke!
      end

      it 'records an attempted rotation audit event' do
        allow(::Gitlab::Audit::Auditor).to receive(:audit).and_call_original

        expect(::Gitlab::Audit::Auditor).to receive(:audit).with(
          hash_including(
            name: failure_event_name,
            author: current_user,
            scope: expected_scope,
            message: "Attempted to rotate #{event_name.delete_suffix('_rotated').humanize(capitalize: false)} " \
              "with id #{token.id} but failed with message: Token already revoked",
            additional_details: hash_including(token_id: token.id, token_name: token.name)
          )
        )

        expect(response).to be_error
      end

      it 'does not record the token IDs of a rotation' do
        allow(::Gitlab::Audit::Auditor).to receive(:audit).and_call_original

        expect(::Gitlab::Audit::Auditor).not_to receive(:audit)
          .with(hash_including(additional_details: hash_including(:created_token_id)))

        response
      end
    end
  end

  def response_token(context)
    PersonalAccessToken.find(context[:additional_details][:created_token_id])
  end

  describe PersonalAccessTokens::RotateService do
    let_it_be(:current_user) { create(:user) }
    let_it_be_with_reload(:token) { create(:personal_access_token, user: current_user) }

    let(:event_name) { 'personal_access_token_rotated' }
    let(:expected_scope) { current_user }

    subject(:response) { described_class.new(current_user, token).execute }

    it_behaves_like 'audits the rotation'

    it 'uses the token owner as the target' do
      allow(::Gitlab::Audit::Auditor).to receive(:audit).and_call_original

      expect(::Gitlab::Audit::Auditor).to receive(:audit)
        .with(hash_including(name: event_name, target: current_user))

      response
    end

    context 'with an impersonation token' do
      let_it_be(:admin) { create(:admin) }
      let_it_be_with_reload(:token) { create(:personal_access_token, :impersonation, user: current_user) }

      subject(:response) { described_class.new(admin, token).execute }

      it 'flags the impersonation token' do
        allow(::Gitlab::Audit::Auditor).to receive(:audit).and_call_original

        expect(::Gitlab::Audit::Auditor).to receive(:audit)
          .with(hash_including(name: event_name, additional_details: hash_including(impersonation: true)))

        response
      end
    end
  end

  # Self-rotation (`POST /:resource/:id/access_tokens/self/rotate`) passes no
  # resource, so the event comes from the bot user's group or project.
  describe PersonalAccessTokens::RotateService, 'when a group or project access token rotates itself' do
    subject(:response) { described_class.new(current_user, token).execute }

    context 'with a group access token' do
      let_it_be(:group) { create(:group) }
      let_it_be_with_reload(:token) { create(:resource_access_token, resource: group) }
      let_it_be(:current_user) { token.user }

      let(:event_name) { 'group_access_token_rotated' }
      let(:expected_scope) { group }

      it_behaves_like 'audits the rotation'

      it 'targets the new token' do
        allow(::Gitlab::Audit::Auditor).to receive(:audit).and_call_original

        expect(::Gitlab::Audit::Auditor).to receive(:audit)
          .with(hash_including(name: event_name, target: an_instance_of(PersonalAccessToken)))

        response
      end
    end

    context 'with a project access token' do
      let_it_be(:project) { create(:project) }
      let_it_be_with_reload(:token) { create(:resource_access_token, resource: project) }
      let_it_be(:current_user) { token.user }

      let(:event_name) { 'project_access_token_rotated' }
      let(:expected_scope) { project }

      it_behaves_like 'audits the rotation'
    end
  end

  describe GroupAccessTokens::RotateService do
    let_it_be(:current_user) { create(:user) }
    let_it_be(:group) { create(:group) }
    let_it_be_with_reload(:token) { create(:resource_access_token, resource: group) }

    let(:event_name) { 'group_access_token_rotated' }
    let(:expected_scope) { group }

    before_all do
      group.add_owner(current_user)
    end

    subject(:response) { described_class.new(current_user, token, group).execute }

    it_behaves_like 'audits the rotation'
  end

  describe ProjectAccessTokens::RotateService do
    let_it_be(:current_user) { create(:user) }
    let_it_be(:project) { create(:project) }
    let_it_be_with_reload(:token) { create(:resource_access_token, resource: project) }

    let(:event_name) { 'project_access_token_rotated' }
    let(:expected_scope) { project }

    before_all do
      project.add_owner(current_user)
    end

    subject(:response) { described_class.new(current_user, token, project).execute }

    it_behaves_like 'audits the rotation'
  end
end
