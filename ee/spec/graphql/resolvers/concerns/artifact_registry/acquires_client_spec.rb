# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ArtifactRegistry::AcquiresClient, feature_category: :artifact_registry do
  let_it_be(:organization) { create(:organization) }
  let_it_be(:other_organization) { create(:organization) }

  let(:adapter_class) do
    Class.new do
      include ::ArtifactRegistry::AcquiresClient

      def initialize(organization)
        @organization = organization
      end

      def format_enabled?(format)
        artifact_registry_format_enabled?(format)
      end

      private

      def artifact_registry_organization
        @organization
      end
    end
  end

  subject(:adapter) { adapter_class.new(organization) }

  describe '#artifact_registry_format_enabled?' do
    using RSpec::Parameterized::TableSyntax

    where(:format, :flag_enabled, :expected) do
      'maven'  | true  | true
      'maven'  | false | true
      'npm'    | true  | true
      'npm'    | false | true
      'debian' | true  | true
      'debian' | false | false
      'docker' | true  | true
      'docker' | false | true
      'oci'    | true  | true
      'oci'    | false | true
      'go'     | true  | true
      'go'     | false | false
      'rpm'    | true  | true
      'rpm'    | false | false
    end

    with_them do
      before do
        stub_feature_flags(artifact_registry_go_debian_rpm: flag_enabled)
      end

      it { expect(adapter.format_enabled?(format)).to eq(expected) }
    end

    context 'when the flag is enabled for a different organization only' do
      before do
        stub_feature_flags(artifact_registry_go_debian_rpm: other_organization)
      end

      it 'refuses go and rpm for this organization', :aggregate_failures do
        expect(adapter.format_enabled?('go')).to be(false)
        expect(adapter.format_enabled?('rpm')).to be(false)
      end

      it 'allows go and rpm for the organization the flag names', :aggregate_failures do
        other_adapter = adapter_class.new(other_organization)

        expect(other_adapter.format_enabled?('go')).to be(true)
        expect(other_adapter.format_enabled?('rpm')).to be(true)
      end
    end
  end
end
