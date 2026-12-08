# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::BackgroundOperation::ReencryptDbKeyBaseFiles, feature_category: :cell do
  include DbKeyBaseHelpers

  # Creating a version touches the state
  let_it_be_with_reload(:state) { create(:terraform_state) }

  # Read before any example stubs the keys
  let!(:old_key) { Settings.db_key_base_keys.last }
  let(:new_key) { SecureRandom.hex(64) }

  def build_operation(
    table_name, cursor_range, connection: ApplicationRecord.connection,
    rotation_id: described_class.current_rotation_id)
    described_class.new(
      min_cursor: [cursor_range.begin],
      max_cursor: [cursor_range.end],
      batch_table: table_name,
      batch_column: :id,
      sub_batch_size: 2,
      pause_ms: 0,
      connection: connection,
      job_arguments: [rotation_id]
    )
  end

  def create_state_version(key)
    create_with_key(key) { create(:terraform_state_version, terraform_state: state) }
  end

  def encrypted_with_current_key?(state_version)
    Terraform::StateVersion.find(state_version.id).file.db_key_base_lockbox(current_key_only: true)
      .decrypt(Terraform::StateVersion.find(state_version.id).file.file.read)
    true
  rescue Lockbox::DecryptionError
    false
  end

  describe '.job_class_name' do
    it 'names this class for every table with encrypted files' do
      Gitlab::Encryption::DbKeyBaseRotation::FileTable.tables.each do |table|
        expect(Gitlab::BackgroundOperation::ReencryptDbKeyBase.job_class_name(table))
          .to eq(described_class.name.demodulize), table.name
      end
    end
  end

  describe '#perform' do
    it 'is the rows operation, so that a change to it covers files too' do
      expect(described_class.instance_method(:perform).owner).to eq(Gitlab::BackgroundOperation::ReencryptDbKeyBase)
    end

    context 'with files on the old key and on the current key' do
      let!(:old_versions) { Array.new(2) { create_state_version(old_key) } }
      let!(:new_version) { create_state_version(new_key) }
      let!(:outside_version) { create_state_version(old_key) }

      let(:operation) { build_operation('terraform_state_versions', old_versions.first.id..new_version.id) }

      before do
        stub_db_key_base_keys(old_key, new_key)
      end

      it 're-encrypts the files on the old key within the cursors', :aggregate_failures do
        operation.perform

        expect(old_versions).to all(satisfy { |version| encrypted_with_current_key?(version) })
        expect(encrypted_with_current_key?(outside_version)).to be(false)
      end

      it 'records the count of each outcome in the job metrics' do
        operation.perform

        expect(operation.batch_metrics.affected_rows)
          .to eq(update_all: [2, 0], skipped: [0, 1], conflict: [0, 0], error: [0, 0])
      end

      it 'skips every file when run again' do
        operation.perform
        operation_again = build_operation('terraform_state_versions', old_versions.first.id..new_version.id)

        operation_again.perform

        expect(operation_again.batch_metrics.affected_rows)
          .to eq(update_all: [0, 0], skipped: [2, 1], conflict: [0, 0], error: [0, 0])
      end
    end

    context 'with a pipeline variables artifact' do
      let_it_be(:pipeline) { create(:ci_pipeline) }

      let!(:artifact) do
        create_with_key(old_key) { create(:ci_pipeline_artifact, :with_pipeline_variables, pipeline: pipeline) }
      end

      before do
        stub_db_key_base_keys(old_key, new_key)
      end

      it 're-encrypts it on the CI database' do
        operation = build_operation('ci_pipeline_artifacts', artifact.id..artifact.id,
          connection: Ci::ApplicationRecord.connection)

        operation.perform

        expect(operation.batch_metrics.affected_rows[:update_all]).to eq([1])
      end
    end

    context 'with a file that no key decrypts' do
      let!(:state_version) { create_state_version(SecureRandom.hex(64)) }

      before do
        stub_db_key_base_keys(old_key, new_key)
        allow(Gitlab::ErrorTracking).to receive(:track_exception)
      end

      it 'logs the counts of the job' do
        expect(Gitlab::AppLogger).to receive(:info).with(
          Labkit::Fields::CLASS_NAME => described_class.name,
          Labkit::Fields::LOG_MESSAGE => 'db_key_base_reencryption_rows_left',
          table_name: 'terraform_state_versions',
          rotation_id: described_class.current_rotation_id,
          reencrypted_count: 0, skipped_count: 0, conflict_count: 0, error_count: 1
        )

        build_operation('terraform_state_versions', state_version.id..state_version.id).perform
      end
    end

    it 'raises before reading a file when the rotation changed' do
      stub_db_key_base_keys(old_key, new_key)
      operation = build_operation('terraform_state_versions', 1..1, rotation_id: 'stale')

      expect(Gitlab::Encryption::DbKeyBaseRotation::FileReencryptor).not_to receive(:new)
      expect { operation.perform }.to raise_error(Gitlab::BackgroundOperation::ReencryptDbKeyBase::RotationMismatchError)
    end

    it 'reads no row for an empty sub-batch, rather than an unbounded range' do
      create_state_version(old_key)
      operation = build_operation('terraform_state_versions', 1..1)

      expect(operation.send(:cursor_range, Terraform::StateVersion.none, %w[id])).to be_empty
    end

    it 'raises for a table without encrypted files' do
      stub_db_key_base_keys(old_key, new_key)

      expect { build_operation('web_hooks', 1..1).perform }
        .to raise_error(ArgumentError, 'web_hooks has no file encrypted with db_key_base')
    end

    it 'raises for a connection that does not serve the table' do
      skip_if_shared_database(:ci)
      stub_db_key_base_keys(old_key, new_key)

      expect { build_operation('ci_pipeline_artifacts', 1..1).perform }
        .to raise_error(ArgumentError, /ci_pipeline_artifacts is in gitlab_ci/)
    end
  end
end
