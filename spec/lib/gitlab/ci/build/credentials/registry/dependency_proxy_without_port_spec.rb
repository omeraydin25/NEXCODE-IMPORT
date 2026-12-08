# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Ci::Build::Credentials::Registry::DependencyProxyWithoutPort, feature_category: :virtual_registry do
  let_it_be(:build) { create(:ci_build) }

  let(:https) { true }
  let(:port) { 443 }

  subject(:credential) { described_class.new(build) }

  before do
    stub_config_setting(host: 'gitlab.example.com', port: port, https: https)
    stub_config(dependency_proxy: { enabled: true })
    stub_container_registry_config(enabled: true, host_port: 'registry.example.com:5050')
  end

  it 'contains dependency proxy credentials for the host without the port' do
    expect(credential).to have_attributes(
      username: 'gitlab-ci-token',
      password: build.token,
      url: 'gitlab.example.com',
      type: 'registry'
    )
  end

  describe '#valid?' do
    subject { credential.valid? }

    it { is_expected.to be(true) }

    context 'when HTTP runs on port 80' do
      let(:https) { false }
      let(:port) { 80 }

      it { is_expected.to be(true) }
    end

    context 'when the port is given as a string' do
      let(:port) { '443' }

      it { is_expected.to be(true) }
    end

    context 'when GitLab runs on a non-default port' do
      let(:port) { 8443 }

      it { is_expected.to be(false) }
    end

    context 'when HTTP runs on port 443' do
      let(:https) { false }

      it { is_expected.to be(false) }
    end

    context 'when the dependency proxy is disabled' do
      before do
        stub_config(dependency_proxy: { enabled: false })
      end

      it { is_expected.to be(false) }
    end

    context 'when the container registry uses the same host' do
      before do
        stub_container_registry_config(enabled: true, host_port: 'gitlab.example.com')
      end

      it { is_expected.to be(false) }

      context 'when the container registry is disabled' do
        before do
          stub_container_registry_config(enabled: false, host_port: 'gitlab.example.com')
        end

        it { is_expected.to be(true) }
      end
    end

    context 'when the feature flag is disabled' do
      before do
        stub_feature_flags(ci_dependency_proxy_credential_without_port: false)
      end

      it { is_expected.to be(false) }
    end
  end
end
