# frozen_string_literal: true

require 'spec_helper'

RSpec.describe API::Entities::Import::Offline::Import, feature_category: :importers do
  subject(:entity) { described_class.new(bulk_import).as_json }

  context 'when the import has an offline configuration' do
    let_it_be(:bulk_import) { create(:bulk_import, :with_offline_configuration, :finished) }

    it 'exposes the correct attributes' do
      expect(entity).to include(
        id: bulk_import.id,
        status: bulk_import.status_name,
        created_at: bulk_import.created_at,
        updated_at: bulk_import.updated_at,
        has_failures: bulk_import.has_failures,
        bucket: bulk_import.offline_configuration.bucket,
        export_prefix: bulk_import.offline_configuration.export_prefix
      )
    end
  end

  context 'when the import has no offline configuration' do
    let_it_be(:bulk_import) { build_stubbed(:bulk_import, :offline) }

    it 'exposes bucket and export_prefix as nil' do
      expect(entity).to include(bucket: nil, export_prefix: nil)
    end
  end
end
