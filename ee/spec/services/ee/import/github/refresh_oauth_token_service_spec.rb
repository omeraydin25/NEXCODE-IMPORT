# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ::Import::Github::RefreshOauthTokenService, feature_category: :importers do
  let_it_be(:user) { create(:user) }
  let_it_be_with_reload(:project) { create(:project, :github_import) }

  let(:sync_owner) { user }

  subject(:service) { described_class.new(project, credential_only: true) }

  before do
    project.import_data.update!(credentials: { user: 'ghu_copy' })

    credential = create(:import_user_credential, user: user)
    project.import_data.merge_data('user_credential_id' => credential.id)
    credential.destroy!

    create(:import_sync_repository, project: project, connected_by_user: sync_owner)
  end

  context 'when the linked credential row is missing on a sync repository' do
    context 'when the flag is on for the connected user' do
      before do
        stub_feature_flags(github_import_reuse_user_credential: user)
      end

      it 'fails closed without reading the import copy' do
        expect(service).to be_credential_only
        expect(service.current_token).to be_nil
      end
    end

    context 'when the flag is disabled for the connected user' do
      before do
        stub_feature_flags(github_import_reuse_user_credential: create(:user))
      end

      it 'uses the import copy' do
        expect(service).not_to be_credential_only
        expect(service.current_token).to eq('ghu_copy')
      end
    end
  end

  context 'when the linked credential belongs to the connected user, not the creator' do
    let!(:credential) do
      create(:import_user_credential, user: user, access_token: 'ghu_linked', refresh_token: nil, expires_at: nil)
    end

    before do
      project.import_data.merge_data('user_credential_id' => credential.id)
      stub_feature_flags(github_import_reuse_user_credential: user)
    end

    it 'reads the linked credential' do
      expect(project.creator).not_to eq(user)
      expect(service.stored_token).to eq('ghu_linked')
    end
  end

  context 'when the linked credential belongs to someone else than the connected user' do
    let!(:credential) do
      create(:import_user_credential, user: create(:user), access_token: 'ghu_other', refresh_token: nil,
        expires_at: nil)
    end

    before do
      project.import_data.merge_data('user_credential_id' => credential.id)
      stub_feature_flags(github_import_reuse_user_credential: user)
    end

    it 'warns and uses the import copy' do
      expect(Gitlab::GithubImport::Logger).to receive(:warn).with(
        hash_including(message: 'Linked GitHub credential belongs to another user, using the import copy')
      ).at_least(:once)

      expect(service).not_to be_credential_only
      expect(service.stored_token).to eq('ghu_copy')
    end
  end

  context 'when the linked credential belongs to the creator but the connected user is someone else' do
    let!(:credential) do
      create(:import_user_credential, user: project.creator, access_token: 'ghu_creator', refresh_token: nil,
        expires_at: nil)
    end

    before do
      project.import_data.merge_data('user_credential_id' => credential.id)
      stub_feature_flags(github_import_reuse_user_credential: user)
    end

    it 'warns and uses the import copy' do
      expect(Gitlab::GithubImport::Logger).to receive(:warn).with(
        hash_including(message: 'Linked GitHub credential belongs to another user, using the import copy')
      ).at_least(:once)

      expect(service).not_to be_credential_only
      expect(service.stored_token).to eq('ghu_copy')
    end
  end

  context 'when the sync repository has no connecting user' do
    let!(:credential) do
      create(:import_user_credential, user: user, access_token: 'ghu_linked', refresh_token: nil, expires_at: nil)
    end

    before do
      project.import_data.merge_data('user_credential_id' => credential.id)
      project.import_sync_repository.update!(connected_by_user: nil)
      stub_feature_flags(github_import_reuse_user_credential: true)
    end

    it 'fails closed without reading the import copy' do
      expect(service).to be_credential_only
      expect(service.current_token).to be_nil
    end
  end

  context 'when the linked credential expires and the connected user is blocked' do
    let(:sync_owner) { create(:user, :blocked) }
    let!(:credential) do
      create(:import_user_credential, user: sync_owner, access_token: 'ghu_linked', refresh_token: 'ghr_linked',
        expires_at: 1.hour.from_now)
    end

    before do
      project.import_data.merge_data('user_credential_id' => credential.id)
      stub_feature_flags(github_import_reuse_user_credential: sync_owner)
    end

    it 'fails closed without reading the import copy' do
      expect(service).to be_credential_only
      expect(service.current_token).to be_nil
    end
  end

  context 'when the flag is off and the sync repository has no connecting user' do
    let(:sync_owner) { nil }

    before do
      stub_feature_flags(github_import_reuse_user_credential: false)
    end

    it 'uses the import copy' do
      expect(service).not_to be_credential_only
      expect(service.current_token).to eq('ghu_copy')
    end
  end

  context 'when a plain import runs for a project whose sync repository is connected by another user' do
    let!(:credential) do
      create(:import_user_credential, user: project.creator, access_token: 'ghu_creator', refresh_token: nil,
        expires_at: nil)
    end

    subject(:plain_service) { described_class.new(project) }

    before do
      project.import_data.merge_data('user_credential_id' => credential.id)
      stub_feature_flags(github_import_reuse_user_credential: project.creator)
    end

    it 'reads the linked credential of the creator' do
      expect(project.creator).not_to eq(user)
      expect(plain_service.stored_token).to eq('ghu_creator')
    end
  end
end
