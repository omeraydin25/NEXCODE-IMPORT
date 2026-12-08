# frozen_string_literal: true

require 'spec_helper'

RSpec.describe CreateGithubWebhookWorker, feature_category: :continuous_integration do
  include GrapePathHelpers::NamedRouteMatcher

  let(:project) do
    create(
      :project,
      import_source: 'foo/bar',
      import_type: 'github',
      import_data_attributes: { credentials: { user: 'gh_token' } }
    )
  end

  subject do
    described_class.new
  end

  describe '#perform' do
    before do
      project.ensure_external_webhook_token
      project.save!
    end

    it 'creates the webhook' do
      expect_next_instance_of(Gitlab::LegacyGithubImport::Client) do |instance|
        expect(instance).to receive(:create_hook)
          .with(
            'foo/bar',
            'web',
            {
              url: "http://localhost#{api_v4_projects_mirror_pull_path(id: project.id)}",
              content_type: 'json',
              secret: project.external_webhook_token,
              insecure_ssl: 1
            },
            {
              events: %w[push pull_request],
              active: true
            }
          )
      end

      subject.perform(project.id)
    end

    context 'with a linked user credential' do
      let(:credential) { create(:import_user_credential, user: project.creator, access_token: 'gh_linked') }

      before do
        project.update!(import_url: 'https://github.com/foo/bar.git')
        project.import_data.merge_data('user_credential_id' => credential.id)
        project.import_data.save!
      end

      it 'creates the webhook with the credential token' do
        client = Gitlab::LegacyGithubImport::Client.new('gh_linked')
        allow(Gitlab::LegacyGithubImport::Client).to receive(:new).with('gh_linked').and_return(client)
        expect(client).to receive(:create_hook)

        subject.perform(project.id)
      end
    end
  end
end
