# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Geo::ProjectImportExportRelationExportUploadUpload, feature_category: :geo_replication do
  include ::EE::GeoHelpers

  it { expect(described_class.table_name).to eq('project_import_export_relation_export_upload_uploads') }
  it { expect(described_class.primary_key).to eq('id') }
  it { expect(described_class.superclass).to eq(::Upload) }

  describe 'Geo replication' do
    describe 'associations' do
      it 'has one verification state table class' do
        is_expected
          .to have_one(:project_import_export_relation_export_upload_upload_state)
          .class_name('Geo::ProjectImportExportRelationExportUploadUploadState')
          .inverse_of(:project_import_export_relation_export_upload_upload)
          .autosave(false)
      end
    end

    include_examples 'a verifiable model for verification state' do
      # The factory creates the record via Upload, which may trigger
      # save_partition_verification_details and create the state row.
      # The shared example expects save! to create the state row
      # (count change by 1), so we delete any pre-existing state row
      # and reload the record to clear the cached association.
      let(:verifiable_model_record) do
        record = create(:geo_project_import_export_relation_export_upload_upload)
        described_class.verification_state_table_class.where(project_import_export_relation_export_upload_upload_id:
                                                               record.id).delete_all
        record.reload
      end

      let(:unverifiable_model_record) do
        record = create(:geo_project_import_export_relation_export_upload_upload, :remote_store)
        described_class.verification_state_table_class.where(project_import_export_relation_export_upload_upload_id:
                                                               record.id).delete_all
        record.reload
      end
    end

    describe 'replication/verification' do
      let_it_be(:group_1) { create(:group, organization: create(:organization)) }
      let_it_be(:group_2) { create(:group, organization: create(:organization)) }
      let_it_be(:nested_group_1) { create(:group, parent: group_1) }
      let_it_be(:project_1) { create(:project, group: group_1) }
      let_it_be(:project_2) { create(:project, group: nested_group_1) }
      let_it_be(:project_3) { create(:project, group: group_2) }

      let_it_be(:first_replicable_and_in_selective_sync) do
        create(:geo_project_import_export_relation_export_upload_upload,
          parent_model: create(:project_import_export_relation_export_upload, project: project_1))
      end

      let_it_be(:second_replicable_and_in_selective_sync) do
        create(:geo_project_import_export_relation_export_upload_upload,
          parent_model: create(:project_import_export_relation_export_upload, project: project_2))
      end

      let_it_be(:third_replicable_on_object_storage_and_in_selective_sync) do
        create(:geo_project_import_export_relation_export_upload_upload, :remote_store,
          parent_model: create(:project_import_export_relation_export_upload, project: project_1))
      end

      let_it_be(:last_replicable_and_not_in_selective_sync) do
        create(:geo_project_import_export_relation_export_upload_upload,
          parent_model: create(:project_import_export_relation_export_upload, project: project_3))
      end

      include_examples 'Geo Framework selective sync behavior'
    end
  end
end
