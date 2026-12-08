# frozen_string_literal: true

require 'spec_helper'

RSpec.describe API::ResourceAccessTokens::SelfRotation, feature_category: :system_access do
  before do
    stub_licensed_features(audit_events: true)
  end

  shared_examples 'audits the self-rotation in the resource' do |source_type|
    let(:path) { "/#{source_type}s/#{resource.id}/access_tokens/self/rotate" }

    subject(:rotate_token) { post api(path, personal_access_token: token) }

    it "records a #{source_type}_access_token_rotated event scoped to the #{source_type}" do
      rotate_token

      expect(response).to have_gitlab_http_status(:ok)

      events = AuditEventReader.by_entity(resource.class.name, resource.id)
        .select { |event| event.details[:event_name] == "#{source_type}_access_token_rotated" }

      expect(events.size).to eq(1)
      expect(events.first.author_id).to eq(token.user_id)
      expect(events.first.details).to include(revoked_token_id: token.id, created_token_id: json_response['id'])
    end

    it 'does not record a personal_access_token_rotated event' do
      rotate_token

      expect(AuditEventReader.all.map { |event| event.details[:event_name] })
        .not_to include('personal_access_token_rotated')
    end
  end

  context 'when the resource is a project' do
    let_it_be(:resource) { create(:project) }
    let(:token) { create(:resource_access_token, resource: resource, scopes: [Gitlab::Auth::API_SCOPE]) }

    it_behaves_like 'audits the self-rotation in the resource', 'project'
  end

  context 'when the resource is a group' do
    let_it_be(:resource) { create(:group) }
    let(:token) { create(:resource_access_token, resource: resource, scopes: [Gitlab::Auth::API_SCOPE]) }

    it_behaves_like 'audits the self-rotation in the resource', 'group'
  end
end
