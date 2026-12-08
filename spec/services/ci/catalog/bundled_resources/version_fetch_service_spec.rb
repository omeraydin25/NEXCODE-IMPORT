# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ci::Catalog::BundledResources::VersionFetchService, feature_category: :pipeline_composition do
  let_it_be_with_reload(:project) { create(:project, :public) }
  let_it_be_with_reload(:catalog_resource) do
    create(:ci_catalog_resource, project: project, verification_level: :gitlab_maintained)
  end

  let_it_be(:bundled_resource) do
    create(:ci_catalog_bundled_resource, server_fqdn: Gitlab.config.gitlab.server_fqdn, full_path: project.full_path)
  end

  let_it_be(:version) do
    create(:ci_catalog_bundled_resource_version, bundled_resource: bundled_resource, semver: '1.2.0')
  end

  let(:params) { { server_fqdn: Gitlab.config.gitlab.server_fqdn, full_path: project.full_path, semver: '1.2.0' } }

  subject(:execute) { described_class.new(**params).execute }

  shared_examples 'a bundled version that is not found' do
    it 'returns not found', :aggregate_failures do
      expect(execute).to be_error
      expect(execute.reason).to eq(:not_found)
    end
  end

  it 'returns the version with its bundled resource', :aggregate_failures do
    expect(execute).to be_success
    expect(execute.payload).to eq(bundled_resource: bundled_resource, version: version)
  end

  context 'when the server_fqdn has a different case' do
    let(:params) { super().merge(server_fqdn: Gitlab.config.gitlab.server_fqdn.upcase) }

    it { is_expected.to be_success }
  end

  context 'when the server_fqdn is another server' do
    let(:params) { super().merge(server_fqdn: 'other.example.com') }

    it_behaves_like 'a bundled version that is not found'
  end

  context 'when the version does not exist' do
    let(:params) { super().merge(semver: '9.9.9') }

    it_behaves_like 'a bundled version that is not found'
  end

  context 'when the semver is not valid' do
    let(:params) { super().merge(semver: 'main') }

    it_behaves_like 'a bundled version that is not found'
  end

  context 'when the project is no longer public' do
    before do
      project.update!(visibility_level: Gitlab::VisibilityLevel::PRIVATE)
    end

    it_behaves_like 'a bundled version that is not found'
  end

  context 'when the catalog resource is no longer GitLab maintained' do
    before do
      catalog_resource.update!(verification_level: :unverified)
    end

    it_behaves_like 'a bundled version that is not found'
  end
end
