# frozen_string_literal: true

require 'spec_helper'

RSpec.describe VirtualRegistries::Packages::Maven::Cache::Entries::CreateOrUpdateService, :aggregate_failures, feature_category: :virtual_registry do
  let_it_be(:registry) { create(:virtual_registries_packages_maven_registry) }
  let_it_be(:project) { create(:project, namespace: registry.group) }
  let_it_be(:user) { create(:user, owner_of: registry.group) }
  let_it_be(:path) { 'com/test/package/1.2.3/package-1.2.3.pom' }
  let_it_be(:upstream, freeze: false) { create(:virtual_registries_packages_maven_upstream, registries: [registry]) }

  let(:etag) { 'test' }
  let(:last_modified) { 'Fri, 02 Jan 2026 00:00:00 GMT' }
  let(:content_type) { 'text/xml' }
  let(:params) { { path: path, file: file, etag: etag, content_type: content_type, last_modified: last_modified } }
  let(:file) do
    UploadedFile.new(
      Tempfile.new(etag).tap { |tempfile| File.write(tempfile, "test\n") }.path,
      sha1: '4e1243bd22c66e76c2ba9eddc1f91394e57f9f83',
      md5: 'd8e8fca2dc0f896fd7cb4cb0031ba249'
    )
  end

  let(:service) do
    described_class.new(upstream: upstream, current_user: user, params: params)
  end

  describe '#execute' do
    subject(:execute) { service.execute }

    shared_examples 'returning a service response success response' do
      shared_examples 'creating a new cache entry' do |with_md5: 'd8e8fca2dc0f896fd7cb4cb0031ba249'|
        it 'returns a success service response', :freeze_time do
          expect_next_instance_of(::VirtualRegistries::Packages::Maven::Cache::Remote::Entry) do |expected_cache_entry|
            expect(expected_cache_entry).to receive(:bump_downloads_count)
          end

          expect { execute }.to change { upstream.cache_entries.count }.by(1)
          expect(execute).to be_success

          last_cache_entry = upstream.cache_entries.last
          expect(execute.payload).to eq(cache_entry: last_cache_entry)

          expect(last_cache_entry).to have_attributes(
            group_id: registry.group.id,
            upstream_checked_at: Time.zone.now,
            relative_path: "/#{path}",
            upstream_etag: etag,
            upstream_last_modified_at: Time.httpdate(last_modified),
            content_type: content_type,
            file_sha1: '4e1243bd22c66e76c2ba9eddc1f91394e57f9f83',
            file_md5: with_md5
          )
        end
      end

      it_behaves_like 'creating a new cache entry'

      context 'without a Last-Modified header' do
        let(:last_modified) { nil }

        it 'leaves the upstream modification time unset' do
          expect(execute).to be_success
          expect(upstream.cache_entries.last.upstream_last_modified_at).to be_nil
        end
      end

      context 'with an invalid Last-Modified header' do
        let(:last_modified) { 'invalid' }

        it 'caches the file without a modification time' do
          expect(execute).to be_success
          expect(upstream.cache_entries.last.upstream_last_modified_at).to be_nil
        end
      end

      context 'with a nil content_type' do
        let(:params) { super().merge(content_type: nil) }

        it 'creates a cache entry with a default content_type' do
          expect { execute }.to change { upstream.cache_entries.count }.by(1)
          expect(execute).to be_success

          expect(upstream.cache_entries.last).to have_attributes(content_type: 'application/octet-stream')
        end
      end

      context 'with an error' do
        it 'returns an error response and log the error' do
          expect(::VirtualRegistries::Packages::Maven::Cache::Remote::Entry)
            .to receive(:create_or_update_by!).and_raise(ActiveRecord::RecordInvalid)
          expect(::Gitlab::ErrorTracking).to receive(:track_exception)
            .with(
              instance_of(ActiveRecord::RecordInvalid),
              upstream_id: upstream.id,
              group_id: upstream.group_id,
              class: described_class.name
            )
          expect { execute }.not_to change { upstream.cache_entries.count }
        end
      end

      context 'in FIPS mode', :fips_mode do
        it_behaves_like 'creating a new cache entry', with_md5: nil
      end
    end

    context 'with a User', :sidekiq_inline do
      it_behaves_like 'returning a service response success response'

      context 'with an existing cache entry' do
        let_it_be(:cache_entry, freeze: false) do
          create(
            :virtual_registries_packages_maven_cache_remote_entry,
            group: upstream.group,
            upstream: upstream,
            relative_path: "/#{path}"
          )
        end

        context 'when the replacement has no Last-Modified header' do
          let(:last_modified) { nil }

          it 'clears the previous upstream modification time' do
            cache_entry.update!(upstream_last_modified_at: Time.utc(2026, 1, 2))

            expect(execute).to be_success
            expect(cache_entry.reload.upstream_last_modified_at).to be_nil
          end
        end

        it 'updates it', :freeze_time do
          last_cache_entry = upstream.cache_entries.last

          expect { execute }.to not_change { upstream.cache_entries.count }
            .and change { last_cache_entry.reset.downloads_count }.by(1)
            .and change { last_cache_entry.downloaded_at }.to(Time.current)

          is_expected.to be_success.and have_attributes(payload: { cache_entry: last_cache_entry })

          expect(last_cache_entry).to have_attributes(
            upstream_checked_at: Time.zone.now,
            upstream_etag: etag
          )
        end
      end
    end

    context 'with a temp upload from object storage' do
      include ExclusiveLeaseHelpers

      let(:config) { ::Gitlab.config.dependency_proxy.object_store }
      let(:directory) { fog_connection.directories.new(key: config.remote_directory) }
      let(:remote_id) { 'refetched' }
      let(:temp_path) { "#{ObjectStorage::TMP_UPLOAD_PATH}/#{remote_id}" }
      let(:new_sha1) { 'ca527369d9e8c1e081558bd92f90f65c4eb77e21' }
      let(:file) { UploadedFile.new(nil, filename: 'file', remote_id: remote_id, size: 11, sha1: new_sha1) }

      let!(:fog_connection) do
        # An earlier example can cache a real Fog connection for these credentials before Fog is mocked.
        # Fix in the helper: https://gitlab.com/gitlab-org/gitlab/-/work_items/634569
        allow(::ObjectStorage::DirectUploadStorage).to receive(:connection_cache).and_return({})

        stub_object_storage_uploader(
          config: config, uploader: ::VirtualRegistries::Cache::EntryUploader, direct_upload: true
        )
      end

      before do
        directory.files.create(key: temp_path, body: 'new content') # rubocop:disable Rails/SaveBang -- Fog file, not a model
      end

      context 'with an existing remote cache entry' do
        let!(:cache_entry) do
          create(
            :virtual_registries_packages_maven_cache_remote_entry,
            upstream: upstream,
            relative_path: "/#{path}",
            file_store: ObjectStorage::Store::REMOTE
          )
        end

        let(:object_storage_key) { cache_entry.object_storage_key }

        it 'copies the upload onto the entry key, then updates the loaded row' do
          expect(Gitlab::AppJsonLogger).to receive(:info).with(
            hash_including(message: 'Copied refetched Maven virtual registry cache entry', size: 11)
          )
          expect(::VirtualRegistries::Packages::Maven::Cache::Remote::Entry).not_to receive(:create_or_update_by!)

          expect(execute).to be_success
          expect(execute.payload[:cache_entry]).to eq(cache_entry)
          expect(execute.payload[:cache_entry].file.path).not_to include(ObjectStorage::TMP_UPLOAD_PATH)
          expect(cache_entry.reload).to have_attributes(
            object_storage_key: object_storage_key,
            file_sha1: new_sha1,
            upstream_last_modified_at: Time.httpdate(last_modified)
          )
          expect(cache_entry.file.read).to eq('new content')
        end

        it 'refreshes the group dependency proxy size when the size changes' do
          expect(Groups::UpdateStatisticsWorker).to receive(:perform_async)
            .with(upstream.group_id, ['dependency_proxy_size'])

          expect(execute).to be_success
        end

        context 'when the copy fails' do
          before do
            allow_next_instance_of(::CarrierWave::Storage::Fog::File) do |fog_file|
              allow(fog_file).to receive(:copy_to).and_raise(Excon::Error::Socket)
            end
          end

          it 'does not update the row' do
            expect { execute }.not_to change { cache_entry.reload.file_sha1 }
            expect(execute).to be_error
          end
        end

        context 'when the new row is invalid' do
          before do
            allow_next_found_instance_of(::VirtualRegistries::Packages::Maven::Cache::Remote::Entry) do |entry|
              allow(entry).to receive(:validate!).and_raise(ActiveRecord::RecordInvalid)
            end
          end

          it 'returns an error without copying' do
            original_sha1 = cache_entry.file_sha1

            expect(execute).to be_error
            expect(cache_entry.reload).to have_attributes(file_sha1: original_sha1, status: 'default')
            expect(directory.files.get(object_storage_key)&.body).not_to eq('new content')
          end
        end

        context 'when the row update fails after the copy' do
          before do
            allow_next_found_instance_of(::VirtualRegistries::Packages::Maven::Cache::Remote::Entry) do |entry|
              allow(entry).to receive(:save!).and_raise(ActiveRecord::RecordNotSaved)
            end
          end

          it 'returns an error and takes the entry out of the cache' do
            original_sha1 = cache_entry.file_sha1

            expect(execute).to be_error
            expect(directory.files.get(object_storage_key)&.body).to eq('new content')
            expect(cache_entry.reload).to have_attributes(file_sha1: original_sha1, status: 'pending_destruction')
            expect(upstream.default_cache_entries.find_by_relative_path("/#{path}")).to be_nil
          end
        end

        context 'when another refetch holds the lease' do
          before do
            stub_exclusive_lease_taken(
              "virtual_registries:packages:maven:cache_entry:#{upstream.id}:#{Digest::SHA256.hexdigest("/#{path}")}"
            )
          end

          it 'skips the refetch without copying' do
            expect(Gitlab::AppJsonLogger).to receive(:info).with(
              hash_including(message: 'Skipped concurrent Maven virtual registry cache entry refetch')
            )
            expect(::Gitlab::ErrorTracking).not_to receive(:track_exception)

            expect(execute).to be_success
            expect(directory.files.get(object_storage_key)&.body).not_to eq('new content')
            expect(cache_entry.reload.file_sha1).not_to eq(new_sha1)
          end
        end

        context 'when the upload has the bytes the entry already serves' do
          let(:new_sha1) { cache_entry.file_sha1 }
          let(:file) do
            UploadedFile.new(nil, filename: 'file', remote_id: remote_id, size: cache_entry.size, sha1: new_sha1)
          end

          it 'updates the row without copying' do
            expect(execute).to be_success
            expect(directory.files.get(object_storage_key)&.body).not_to eq('new content')
            expect(cache_entry.reload.upstream_etag).to eq(etag)
          end

          context 'when the row update fails' do
            before do
              allow_next_found_instance_of(::VirtualRegistries::Packages::Maven::Cache::Remote::Entry) do |entry|
                allow(entry).to receive(:save!).and_raise(ActiveRecord::RecordNotSaved)
              end
            end

            it 'returns an error and keeps serving the entry, since its bytes did not change' do
              expect(execute).to be_error
              expect(cache_entry.reload.status).to eq('default')
            end
          end

          context 'when the size differs' do
            let(:file) do
              UploadedFile.new(nil, filename: 'file', remote_id: remote_id, size: cache_entry.size + 1, sha1: new_sha1)
            end

            it 'copies the upload' do
              expect(execute).to be_success
              expect(directory.files.get(object_storage_key)&.body).to eq('new content')
            end
          end
        end

        context 'with a final-path upload' do
          before do
            allow(ObjectStorage::PendingDirectUpload).to receive(:exists?).and_return(true)
          end

          it 'updates the entry without copying' do
            expect(execute).to be_success
            expect(directory.files.get(object_storage_key)&.body).not_to eq('new content')
          end
        end

        context 'with an entry in local storage' do
          before do
            cache_entry.update_column(:file_store, ObjectStorage::Store::LOCAL)
          end

          it 'copies the upload onto the entry key and moves the entry to object storage' do
            expect(execute).to be_success
            expect(cache_entry.reload).to have_attributes(
              file_store: ObjectStorage::Store::REMOTE,
              object_storage_key: object_storage_key,
              file_sha1: new_sha1
            )
            expect(cache_entry.file.read).to eq('new content')
          end
        end

        context 'with an upload that has no remote_id' do
          let(:tempfile) { Tempfile.new(etag).tap { |f| f.write('local content') && f.flush } }
          let(:file) { UploadedFile.new(tempfile.path, sha1: new_sha1) }

          it 'updates the entry without copying' do
            expect(execute).to be_success
            expect(directory.files.get(object_storage_key)&.body).not_to eq('new content')
          end
        end

        context 'with a user without permission' do
          let(:user) { create(:user) }

          it 'returns an error without copying' do
            expect(execute).to eq(described_class::ERRORS[:unauthorized])
            expect(directory.files.get(object_storage_key)&.body).not_to eq('new content')
          end
        end
      end

      context 'with no existing cache entry' do
        it 'returns an error without copying or creating a row' do
          expect(execute).to eq(described_class::ENTRY_REMOVED_ERROR)
          expect(upstream.cache_entries).to be_empty
          expect(directory.files.map(&:key)).to contain_exactly(temp_path)
        end
      end

      context 'with a final-path upload from a first fetch' do
        let(:uploader) { ::VirtualRegistries::Cache::EntryUploader }
        let(:object_storage_key) { upstream.object_storage_key }
        let(:remote_id) do
          uploader.workhorse_authorize(
            has_length: true,
            use_final_store_path: true,
            final_store_path_config: { override_path: object_storage_key }
          ).dig(:RemoteObject, :ID)
        end

        before do
          directory.files.create(key: uploader.with_bucket_prefix(object_storage_key), body: 'new content') # rubocop:disable Rails/SaveBang -- Fog file, not a model
        end

        it 'creates the entry on the authorized key' do
          expect { execute }.to change { upstream.cache_entries.count }.by(1)
          expect(execute).to be_success
          expect(upstream.cache_entries.last).to have_attributes(object_storage_key: object_storage_key)
          expect(ObjectStorage::PendingDirectUpload.exists?(uploader.storage_location_identifier, remote_id))
            .to be(false)
        end
      end
    end

    context 'with a DeployToken' do
      let_it_be(:user) { create(:deploy_token, :group, groups: [registry.group], read_virtual_registry: true) }

      it_behaves_like 'returning a service response success response'
    end

    context 'with no path' do
      let(:path) { nil }

      it { is_expected.to eq(described_class::ERRORS[:path_not_present]) }
    end

    context 'with no file' do
      let(:file) { nil }

      it { is_expected.to eq(described_class::ERRORS[:file_not_present]) }
    end

    context 'with an empty file' do
      let(:file) do
        UploadedFile.new(
          Tempfile.new(etag).path,
          sha1: 'da39a3ee5e6b4b0d3255bfef95601890afd80709',
          md5: 'd41d8cd98f00b204e9800998ecf8427e'
        )
      end

      it 'does not create a cache entry' do
        expect { execute }.not_to change { upstream.cache_entries.count }

        is_expected.to eq(described_class::ERRORS[:file_empty])
      end
    end

    context 'with no upstream' do
      let_it_be(:upstream) { nil }

      it { is_expected.to eq(described_class::ERRORS[:unauthorized]) }
    end

    context 'with no permission user' do
      let(:user) { create(:user) }

      it { is_expected.to eq(described_class::ERRORS[:unauthorized]) }
    end

    context 'with skip_permission_check eq true' do
      let(:params) { super().merge({ skip_permission_check: true }) }

      it_behaves_like 'returning a service response success response'
    end
  end
end
