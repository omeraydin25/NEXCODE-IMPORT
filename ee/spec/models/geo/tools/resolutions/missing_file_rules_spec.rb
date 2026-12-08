# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Geo::Tools::Resolutions::MissingFileRules, feature_category: :geo_replication do
  describe '.type_names' do
    it 'lists the rules that are not enabled by default, and their options' do
      expect(described_class.type_names)
        .to contain_exactly('pipeline_artifact', 'pipeline_variables')
    end
  end

  describe '.for' do
    using RSpec::Parameterized::TableSyntax

    where(:model, :types, :rule_class) do
      ::Upload               | []                    | described_class::Upload
      ::Ci::JobArtifact      | []                    | described_class::JobArtifact
      ::Ci::PipelineArtifact | []                    | nil
      ::Ci::PipelineArtifact | %w[pipeline_artifact] | described_class::PipelineArtifact
      ::Ci::PipelineArtifact | %w[pipeline_variables] | described_class::PipelineArtifact
      ::Ci::PipelineArtifact | %w[code_coverage]      | nil
      ::LfsObject            | %w[pipeline_artifact] | nil
    end

    with_them do
      it 'returns the matching rule only when it is enabled' do
        rule = described_class.for(model, types: types)

        if rule_class
          expect(rule).to be_an_instance_of(rule_class)
        else
          expect(rule).to be_nil
        end
      end
    end

    it 'matches subclasses of a rule model' do
      expect(described_class.for(Class.new(::Upload))).to be_an_instance_of(described_class::Upload)
    end
  end

  describe '.type_name_for' do
    it 'returns the opt-in name for an opt-in model' do
      expect(described_class.type_name_for(::Ci::PipelineArtifact)).to eq('pipeline_artifact')
    end

    it 'returns nil for a model that is enabled by default' do
      expect(described_class.type_name_for(::Upload)).to be_nil
    end

    it 'returns nil for a model without a rule' do
      expect(described_class.type_name_for(::LfsObject)).to be_nil
    end
  end

  describe 'rule classes' do
    it 'gives every rule a model, a type name, and a default setting', :aggregate_failures do
      described_class.rule_classes.each do |klass|
        expect(klass.model).to be < ApplicationRecord
        expect(klass.type_name).to be_a(String)
        expect(klass.enabled_by_default?).to be_in([true, false])
        expect(klass.option_names).to all(be_a(String))
      end
    end
  end
end
