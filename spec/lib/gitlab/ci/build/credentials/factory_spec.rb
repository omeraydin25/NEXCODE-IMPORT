# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Ci::Build::Credentials::Factory do
  let(:build) { create(:ci_build, name: 'spinach', stage_idx: 0) }

  subject { described_class.new(build).create! }

  context 'with a stubbed provider' do
    before do
      stub_const('TestProvider', Class.new)

      TestProvider.class_eval do
        def initialize(build); end
      end

      allow_next_instance_of(described_class) do |instance|
        allow(instance).to receive(:providers).and_return([TestProvider])
      end
    end

    context 'when provider is valid' do
      before do
        allow_next_instance_of(TestProvider) do |instance|
          allow(instance).to receive(:valid?).and_return(true)
        end
      end

      it 'generates an array of credentials objects' do
        is_expected.to be_kind_of(Array)
        is_expected.not_to be_empty
        expect(subject.first).to be_kind_of(TestProvider)
      end
    end

    context 'when provider is not valid' do
      before do
        allow_next_instance_of(TestProvider) do |instance|
          allow(instance).to receive(:valid?).and_return(false)
        end
      end

      it 'generates an array without specific credential object' do
        is_expected.to be_kind_of(Array)
        is_expected.to be_empty
      end
    end
  end

  context 'with the dependency proxy enabled on a default port' do
    before do
      stub_config_setting(host: 'gitlab.example.com', port: 443, https: true)
      stub_config(dependency_proxy: { enabled: true })
      stub_container_registry_config(enabled: true, host_port: 'registry.example.com:5050')
    end

    it 'includes the dependency proxy credentials with and without the port' do
      expect(subject.map(&:class)).to include(
        Gitlab::Ci::Build::Credentials::Registry::DependencyProxy,
        Gitlab::Ci::Build::Credentials::Registry::DependencyProxyWithoutPort
      )
    end
  end
end
