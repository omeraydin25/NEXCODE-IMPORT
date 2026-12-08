# frozen_string_literal: true

require 'spec_helper'

RSpec.describe PmApplicationRecord, feature_category: :software_composition_analysis do
  context 'when pm is not configured' do
    before do
      skip 'pm is configured' if Gitlab::Database.has_config?(:pm)
    end

    it 'connects PMDB models to the main database', :aggregate_failures do
      expect(described_class.connection_db_config.name).to eq('main')
      expect(PackageMetadata::ApplicationRecord.connection_db_config.name).to eq('main')
    end

    it 'keeps gitlab_pm on the main connection' do
      expect(Gitlab::Database.gitlab_schemas_for_connection(ApplicationRecord.connection)).to include(:gitlab_pm)
    end
  end
end
