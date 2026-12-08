# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Encryption::DbKeyBaseRotation::FileReencryptor, feature_category: :cell do
  include DbKeyBaseHelpers

  # Creating a version touches the state
  let_it_be_with_reload(:state) { create(:terraform_state) }
  let_it_be(:pipeline) { create(:ci_pipeline) }

  # Read before any example stubs the keys
  let!(:old_key) { Settings.db_key_base_keys.last }
  let(:new_key) { SecureRandom.hex(64) }

  let(:state_content) { fixture_file('terraform/terraform.tfstate') }

  def file_table(name)
    Gitlab::Encryption::DbKeyBaseRotation::FileTable.find(name)
  end

  def create_state_version(key, **attributes)
    create_with_key(key) { create(:terraform_state_version, terraform_state: state, **attributes) }
  end

  def create_pipeline_artifact(key, *traits)
    create_with_key(key) { create(:ci_pipeline_artifact, *traits, pipeline: pipeline) }
  end

  def reencrypt(table_name, records, dry_run: false)
    table = file_table(table_name)

    described_class.new(table, dry_run: dry_run).reencrypt(table.scope.where(id: records.map(&:id)))
  end

  def counts(reencrypted: 0, skipped: 0, conflict: 0, error: 0)
    described_class::Counts.new(reencrypted, skipped, conflict, error)
  end

  def stored_bytes(record)
    record.class.find(record.id).file.file.read
  end

  def read_with_current_key_only(record)
    stub_db_key_base_keys(new_key)

    record.class.find(record.id).file.read
  end

  describe '#reencrypt' do
    context 'with Terraform state versions' do
      let!(:old_version) { create_state_version(old_key) }
      let!(:new_version) { create_state_version(new_key) }

      before do
        stub_db_key_base_keys(old_key, new_key)
      end

      it 're-encrypts the files on an older key and skips the others', :aggregate_failures do
        new_bytes = stored_bytes(new_version)

        expect(reencrypt('terraform_state_versions', [old_version, new_version]))
          .to eq(counts(reencrypted: 1, skipped: 1))

        expect(stored_bytes(new_version)).to eq(new_bytes)
        expect(read_with_current_key_only(old_version)).to eq(state_content)
      end

      it 'stores the file at the same path, with the same mode' do
        path = old_version.file.path
        mode = File.stat(path).mode

        reencrypt('terraform_state_versions', [old_version])

        expect(Terraform::StateVersion.find(old_version.id).file.path).to eq(path)
        expect(File.stat(path).mode).to eq(mode)
        expect(Dir.children(File.dirname(path))).not_to include(a_string_including(".reencrypt-"))
      end

      it 'counts the files without writing them on a dry run' do
        bytes = stored_bytes(old_version)

        expect(reencrypt('terraform_state_versions', [old_version], dry_run: true))
          .to eq(counts(reencrypted: 1))
        expect(stored_bytes(old_version)).to eq(bytes)
      end

      it 'leaves out the versions that are not encrypted' do
        old_version.update_column(:is_encrypted, false)

        expect(reencrypt('terraform_state_versions', [old_version])).to eq(counts)
      end
    end

    context 'with pipeline artifacts' do
      let!(:variables_artifact) { create_pipeline_artifact(old_key, :with_pipeline_variables) }
      let!(:coverage_artifact) { create_pipeline_artifact(old_key, :with_coverage_report) }

      before do
        stub_db_key_base_keys(old_key, new_key)
      end

      it 're-encrypts only the pipeline_variables files', :aggregate_failures do
        coverage_bytes = stored_bytes(coverage_artifact)
        content = Ci::PipelineArtifact.find(variables_artifact.id).file.read

        expect(reencrypt('ci_pipeline_artifacts', [variables_artifact, coverage_artifact]))
          .to eq(counts(reencrypted: 1))

        expect(stored_bytes(coverage_artifact)).to eq(coverage_bytes)
        expect(read_with_current_key_only(variables_artifact)).to eq(content)
      end
    end

    context 'with object storage' do
      let!(:old_version) do
        stub_terraform_state_object_storage
        create_state_version(old_key, file_store: ObjectStorage::Store::REMOTE)
      end

      before do
        stub_db_key_base_keys(old_key, new_key)
      end

      it 'stores the file again at the same key' do
        expect(old_version.file).not_to be_file_storage

        expect(reencrypt('terraform_state_versions', [old_version])).to eq(counts(reencrypted: 1))
        expect(read_with_current_key_only(old_version)).to eq(state_content)
      end

      it 'makes no HEAD request' do
        # CarrierWave's fog file sends a HEAD from its private #file
        allow(CarrierWave::Storage::Fog::File).to receive(:new).and_wrap_original do |method, *args|
          method.call(*args).tap { |fog_file| expect(fog_file).not_to receive(:file) }
        end

        expect(reencrypt('terraform_state_versions', [old_version])).to eq(counts(reencrypted: 1))
      end

      it 'keeps the content type of the object' do
        content_type = old_version.file.fetch_remote_file.content_type

        reencrypt('terraform_state_versions', [old_version])

        expect(Terraform::StateVersion.find(old_version.id).file.fetch_remote_file.content_type).to eq(content_type)
      end

      it 'counts a missing object' do
        allow(Gitlab::ErrorTracking).to receive(:track_exception)
        old_version.file.fetch_remote_file.destroy # rubocop:disable Rails/SaveBang -- a Fog model, which has no destroy!

        expect(reencrypt('terraform_state_versions', [old_version])).to eq(counts(error: 1))
      end

      it 'raises when the GET fails, so that the job is retried' do
        allow_next_instance_of(Terraform::StateUploader) do |uploader|
          allow(uploader).to receive(:fetch_remote_file).and_raise(Excon::Error::Timeout)
        end

        expect { reencrypt('terraform_state_versions', [old_version]) }.to raise_error(Excon::Error::Timeout)
      end
    end

    context 'when the row is gone or moved after its file is read' do
      let!(:old_version) { create_state_version(old_key) }

      before do
        stub_db_key_base_keys(old_key, new_key)
      end

      def change_before_rewrite(reencryptor)
        allow(reencryptor).to receive(:reencrypted).and_wrap_original do |method, *args|
          yield
          method.call(*args)
        end
      end

      it 'counts a conflict when the row is deleted, and writes nothing' do
        path = old_version.file.path
        bytes = File.binread(path)
        table = file_table('terraform_state_versions')
        reencryptor = described_class.new(table)
        change_before_rewrite(reencryptor) { Terraform::StateVersion.where(id: old_version.id).delete_all }

        expect(reencryptor.reencrypt(table.scope.where(id: old_version.id))).to eq(counts(conflict: 1))
        expect(File.binread(path)).to eq(bytes)
      end

      it 'locks the row without waiting for another lock' do
        recorder = ActiveRecord::QueryRecorder.new do
          reencrypt('terraform_state_versions', [old_version])
        end

        expect(recorder.log).to include(a_string_including('FOR NO KEY UPDATE SKIP LOCKED'))
      end

      it 'counts a conflict when the file moved to another store' do
        table = file_table('terraform_state_versions')
        reencryptor = described_class.new(table)
        change_before_rewrite(reencryptor) do
          Terraform::StateVersion.where(id: old_version.id).update_all(file_store: ObjectStorage::Store::REMOTE)
        end

        expect(reencryptor.reencrypt(table.scope.where(id: old_version.id))).to eq(counts(conflict: 1))
      end
    end

    context 'when a file cannot be re-encrypted' do
      let!(:unknown_versions) { Array.new(2) { create_state_version(SecureRandom.hex(64)) } }
      let!(:old_version) { create_state_version(old_key) }

      before do
        stub_db_key_base_keys(old_key, new_key)
        allow(Gitlab::ErrorTracking).to receive(:track_exception)
      end

      it 'counts the files no key decrypts, and reports the first one only', :aggregate_failures do
        expect(reencrypt('terraform_state_versions', [*unknown_versions, old_version]))
          .to eq(counts(reencrypted: 1, error: 2))

        expect(Gitlab::ErrorTracking).to have_received(:track_exception).once.with(
          an_instance_of(described_class::FileError).and(having_attributes(
            message: "terraform_state_versions couldn't re-encrypt a file (Lockbox::DecryptionError)"
          )),
          table_name: 'terraform_state_versions',
          record_id: unknown_versions.first.id
        )
      end

      it 'counts a missing file' do
        FileUtils.rm(old_version.file.path)

        expect(reencrypt('terraform_state_versions', [old_version])).to eq(counts(error: 1))
        expect(Gitlab::ErrorTracking).to have_received(:track_exception).with(
          having_attributes(message: include('MissingFileError')), anything
        )
      end

      it 'counts a row with no file' do
        old_version.update_column(:file, '')

        expect(reencrypt('terraform_state_versions', [old_version])).to eq(counts(error: 1))
        expect(Gitlab::ErrorTracking).to have_received(:track_exception).with(
          having_attributes(message: include('MissingFileError')), anything
        )
      end

      it 'leaves the file when its new bytes decrypt differently', :aggregate_failures do
        bytes = stored_bytes(old_version)
        current_box = instance_double(Lockbox::Encryptor)
        allow(current_box).to receive(:decrypt).with(bytes).and_raise(Lockbox::DecryptionError)
        allow(current_box).to receive(:encrypt).and_return('new bytes')
        allow(current_box).to receive(:decrypt).with('new bytes').and_return('something else')
        allow_next_instance_of(Terraform::StateUploader) do |uploader|
          allow(uploader).to receive(:db_key_base_lockbox).and_call_original
          allow(uploader).to receive(:db_key_base_lockbox).with(current_key_only: true).and_return(current_box)
        end

        expect(reencrypt('terraform_state_versions', [old_version])).to eq(counts(error: 1))
        expect(stored_bytes(old_version)).to eq(bytes)
        expect(Gitlab::ErrorTracking).to have_received(:track_exception).with(
          having_attributes(message: include('RoundTripError')), anything
        )
      end
    end

    context 'when the storage fails' do
      let!(:old_version) { create_state_version(old_key) }

      before do
        stub_db_key_base_keys(old_key, new_key)
      end

      it 'raises, leaving the file and no temporary file, so that the job is retried', :aggregate_failures do
        path = old_version.file.path
        bytes = File.binread(path)
        allow(File).to receive(:rename).and_raise(Errno::EIO)

        expect { reencrypt('terraform_state_versions', [old_version]) }.to raise_error(Errno::EIO)
        expect(File.binread(path)).to eq(bytes)
        expect(Dir.children(File.dirname(path))).not_to include(a_string_including(".reencrypt-"))
      end

      it 'runs the after-rewrite hook when the commit fails after the file is stored', :aggregate_failures do
        table = file_table('terraform_state_versions')
        reencryptor = described_class.new(table)
        allow(table.model).to receive(:transaction).and_wrap_original do |method, *args, &block|
          method.call(*args, &block)
          raise ActiveRecord::ConnectionFailed
        end

        expect(reencryptor).to receive(:after_rewrite).with(having_attributes(id: old_version.id))
        expect { reencryptor.reencrypt(table.scope.where(id: old_version.id)) }
          .to raise_error(ActiveRecord::ConnectionFailed)
        expect(read_with_current_key_only(old_version)).to eq(state_content)
      end

      it 'does not run the after-rewrite hook when the file is not stored' do
        table = file_table('terraform_state_versions')
        reencryptor = described_class.new(table)
        allow(File).to receive(:rename).and_raise(Errno::EIO)

        expect(reencryptor).not_to receive(:after_rewrite)
        expect { reencryptor.reencrypt(table.scope.where(id: old_version.id)) }.to raise_error(Errno::EIO)
      end
    end

    it 'raises database errors, so that the job is retried' do
      table = file_table('terraform_state_versions')
      create_state_version(old_key)
      stub_db_key_base_keys(old_key, new_key)
      allow(table.model).to receive(:transaction).and_raise(ActiveRecord::QueryCanceled)

      expect { described_class.new(table).reencrypt(table.scope) }.to raise_error(ActiveRecord::QueryCanceled)
    end
  end
end
