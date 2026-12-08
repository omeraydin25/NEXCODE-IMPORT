# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Organizations::ArtifactRegistryHelper, :enable_admin_mode, feature_category: :artifact_registry do
  using RSpec::Parameterized::TableSyntax

  # The helper reads the organization's global ID and its path for the route, and writes
  # nothing, so it needs no persisted record.
  let(:organization) { build_stubbed(:organization) }
  let(:slug) { 'resolved-handle' }
  # An admin reads organization users, so they see the Organization access path without IAM.
  let(:user) { build_stubbed(:admin) }

  before do
    allow(helper).to receive(:current_user).and_return(user)
  end

  describe '#artifact_registry_repositories_app_data' do
    subject(:app_data) do
      Gitlab::Json::SafeParser.parse(
        helper.artifact_registry_repositories_app_data(organization, slug, registry_status: 'limit_blocked')
      )
    end

    it 'carries the organization global ID, the slug, the SPA base path, the client base URL, the ' \
      'Organization access path, the registry status, whether GitLab.com subscriptions apply, and the ' \
      'support URL' do
      stub_config(artifact_registry: { api_url: 'https://artifact-registry.example.com' })

      expect(app_data).to eq(
        'organization_gid' => organization.to_global_id.to_s,
        'slug' => slug,
        'base_path' => helper.artifact_registry_repositories_organization_path(organization, slug),
        'client_base_url' => 'https://artifact-registry.example.com',
        'organization_access_path' => helper.artifact_registry_access_organization_path(organization),
        'registry_status' => 'limit_blocked',
        'gitlab_com_subscriptions' => false,
        'support_url' => 'https://support.gitlab.com'
      )
    end

    context 'when GitLab.com subscriptions are available', :saas_gitlab_com_subscriptions do
      it { expect(app_data['gitlab_com_subscriptions']).to be(true) }
    end

    describe 'the Organization access path' do
      context 'when the `organization_access_ui` feature flag is disabled' do
        before do
          stub_feature_flags(organization_access_ui: false)
        end

        it { expect(app_data['organization_access_path']).to be_nil }
      end

      context 'when the `organization_access_ui` feature flag is enabled only for the user' do
        before do
          stub_feature_flags(organization_access_ui: user)
        end

        it 'carries the Organization access path' do
          expect(app_data['organization_access_path'])
            .to eq(helper.artifact_registry_access_organization_path(organization))
        end
      end

      context 'when the user cannot read organization users' do
        let(:user) { build_stubbed(:user) }

        before do
          allow(::ArtifactRegistry::AccessManagerCheckService).to receive(:cached_execute)
            .with(current_user: user, organization: organization).and_return(false)
        end

        it { expect(app_data['organization_access_path']).to be_nil }

        context 'when the user is an Artifact Admin' do
          before do
            allow(::ArtifactRegistry::AccessManagerCheckService).to receive(:cached_execute)
              .with(current_user: user, organization: organization).and_return(true)
          end

          it 'carries the Organization access path' do
            expect(app_data['organization_access_path'])
              .to eq(helper.artifact_registry_access_organization_path(organization))
          end
        end
      end
    end

    describe 'the client base URL' do
      let(:artifact_registry_config) { { api_url: api_url } }

      before do
        stub_config(artifact_registry: artifact_registry_config)
      end

      context 'when no usable origin is configured' do
        where(:case_name, :api_url) do
          'the instance configures no Artifact Registry' | nil
          'the value names a scheme no client speaks'    | 'ftp://artifact-registry.example.com'
          'the value names no host'                      | 'https://'
          'the value embeds a credential'                | 'https://user:pass@artifact-registry.example.com'
        end

        with_them do
          it { expect(app_data['client_base_url']).to be_nil }
        end
      end

      # `api_url` has no production default, so the key can be absent outright. Reading it
      # must not raise on a view that renders on every repositories page.
      context 'when the api_url key is not set at all' do
        let(:artifact_registry_config) { {} }

        it { expect(app_data['client_base_url']).to be_nil }
      end
    end
  end

  describe '#artifact_registry_setup_app_data' do
    subject(:app_data) do
      Gitlab::Json::SafeParser.parse(helper.artifact_registry_setup_app_data(organization))
    end

    before do
      stub_config(artifact_registry: { api_url: 'https://artifact-registry.example.com' })
    end

    it 'carries the organization path and the client base URL, and no other key' do
      expect(app_data).to eq(
        'organization_path' => organization.path,
        'client_base_url' => 'https://artifact-registry.example.com'
      )
    end
  end
end
