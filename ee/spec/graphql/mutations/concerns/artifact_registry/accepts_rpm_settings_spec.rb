# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ArtifactRegistry::AcceptsRpmSettings, feature_category: :artifact_registry do
  [
    ::Mutations::ArtifactRegistry::Repositories::Create,
    ::Mutations::ArtifactRegistry::Repositories::Update
  ].each do |mutation_class|
    context "with #{mutation_class}" do
      subject(:argument) { mutation_class.arguments['rpmSettings'] }

      it 'declares the rpmSettings argument as an optional RPM settings input', :aggregate_failures do
        expect(argument).to be_present
        expect(argument.type).to eq(::Types::ArtifactRegistry::RpmSettingsInputType)
      end
    end
  end
end
