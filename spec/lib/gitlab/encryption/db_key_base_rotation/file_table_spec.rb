# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Encryption::DbKeyBaseRotation::FileTable, feature_category: :cell do
  describe '.tables' do
    it 'covers every model whose uploader derives its Lockbox key from db_key_base' do
      Rails.application.eager_load! unless Rails.application.config.eager_load

      tables = ApplicationRecord.descendants.reject(&:abstract_class?).filter_map do |model|
        uploaders = model.respond_to?(:uploaders) ? model.uploaders.values : []
        next unless uploaders.any? { |uploader| uploader.include?(Gitlab::Encryption::DbKeyBaseLockboxKeys) }

        model.table_name
      end

      expect(described_class.tables.map(&:name)).to match_array(tables.uniq)
    end

    it 'mounts the uploader as file on each model' do
      described_class.tables.each do |table|
        expect(table.model.uploaders[:file]).to include(Gitlab::Encryption::DbKeyBaseLockboxKeys), table.name
      end
    end
  end

  describe '.find' do
    it 'returns nil for a table without encrypted files' do
      expect(described_class.find('web_hooks')).to be_nil
    end
  end

  describe '#filter' do
    let_it_be(:pipeline) { create(:ci_pipeline) }
    let_it_be(:variables_artifact) { create(:ci_pipeline_artifact, :with_pipeline_variables, pipeline: pipeline) }
    let_it_be(:coverage_artifact) { create(:ci_pipeline_artifact, :with_coverage_report, pipeline: pipeline) }

    it 'keeps the rows with an encrypted file' do
      table = described_class.find('ci_pipeline_artifacts')

      expect(table.filter(table.scope)).to contain_exactly(variables_artifact)
    end
  end
end
