# frozen_string_literal: true

require 'spec_helper'

RSpec.describe VirtualRegistries::Container::Cache::Entries::CreateOrUpdateService, :aggregate_failures, feature_category: :virtual_registry do
  let_it_be(:registry) { create(:virtual_registries_container_registry) }
  let_it_be(:project) { create(:project, namespace: registry.group) }
  let_it_be(:user) { create(:user, owner_of: registry.group) }
  let_it_be(:path) { "#{path}-#{SecureRandom.hex(4)}" }
  let_it_be(:upstream, freeze: false) { create(:virtual_registries_container_upstream, registries: [registry]) }

  let(:etag) { 'test' }
  let(:content_type) { 'text/xml' }
  let(:params) { { path: path, file: file, etag: etag, content_type: content_type } }
  let(:file) do
    UploadedFile.new(
      Tempfile.new('cache_entry').tap { |tempfile| File.write(tempfile, "test\n") }.path,
      sha1: '4e1243bd22c66e76c2ba9eddc1f91394e57f9f83'
    )
  end

  let(:service) do
    described_class.new(upstream: upstream, current_user: user, params: params)
  end

  describe '#execute' do
    subject(:execute) { service.execute }

    shared_examples 'returning a service response success response' do
      shared_examples 'creating a new cache entry' do
        let_it_be(:path) do
          "my/image/blobs/sha256:abc123def456abc123def456abc123def456abc123def456abc123def456abcd"
        end

        it 'returns a success service response', :freeze_time do
          expect_next_instance_of(::VirtualRegistries::Container::Cache::Remote::Entry) do |expected_cache_entry|
            expect(expected_cache_entry).to receive(:bump_downloads_count)
          end

          expect { execute }.to change { upstream.cache_remote_entries.count }.by(1)
          expect(execute).to be_success

          last_cache_entry = upstream.cache_remote_entries.last
          expect(execute.payload).to eq(cache_entry: last_cache_entry)

          expect(last_cache_entry).to have_attributes(
            group_id: registry.group.id,
            upstream_checked_at: Time.zone.now,
            relative_path: "/#{path}",
            upstream_etag: etag,
            content_type: content_type,
            digest: 'sha256:abc123def456abc123def456abc123def456abc123def456abc123def456abcd',
            file_sha1: '4e1243bd22c66e76c2ba9eddc1f91394e57f9f83'
          )
        end
      end

      shared_examples 'updating an existing cache entry' do
        let_it_be(:path) { "#{path}-existing" }
        let_it_be(:cache_entry, freeze: false) do
          create(
            :virtual_registries_container_cache_remote_entry,
            group: upstream.group,
            upstream: upstream,
            relative_path: "/#{path}"
          )
        end

        it 'updates it', :freeze_time, :sidekiq_inline do
          last_cache_entry = upstream.cache_remote_entries.last

          expect { execute }.to not_change { upstream.cache_remote_entries.count }
            .and change { last_cache_entry.reset.downloads_count }.by(1)
            .and change { last_cache_entry.downloaded_at }.to(Time.current)

          is_expected.to be_success.and have_attributes(payload: { cache_entry: last_cache_entry })

          expect(last_cache_entry).to have_attributes(
            upstream_checked_at: Time.zone.now,
            upstream_etag: etag
          )
        end
      end

      it_behaves_like 'creating a new cache entry'
      it_behaves_like 'updating an existing cache entry'

      context 'with a nil content_type' do
        let(:params) { super().merge(content_type: nil) }

        it 'creates a cache entry with a default content_type' do
          expect { execute }.to change { upstream.cache_remote_entries.count }.by(1)
          expect(execute).to be_success

          expect(upstream.cache_remote_entries.last).to have_attributes(content_type: 'application/octet-stream')
        end
      end

      context 'with an error' do
        it 'returns an error response and log the error' do
          expect(::VirtualRegistries::Container::Cache::Remote::Entry)
            .to receive(:create_or_update_by!).and_raise(ActiveRecord::RecordInvalid)
          expect(::Gitlab::ErrorTracking).to receive(:track_exception)
            .with(
              instance_of(ActiveRecord::RecordInvalid),
              upstream_id: upstream.id,
              group_id: upstream.group_id,
              class: described_class.name
            )
          expect { execute }.not_to change { upstream.cache_remote_entries.count }
        end
      end

      context 'with a manifest requested by tag' do
        let_it_be(:path) { "my/image/manifests/3.23" }
        let(:etag) { 'sha256:abc123def456abc123def456abc123def456abc123def456abc123def456abcd' }

        it 'extracts digest from etag when path does not contain digest' do
          expect_next_instance_of(::VirtualRegistries::Container::Cache::Remote::Entry) do |expected_cache_entry|
            expect(expected_cache_entry).to receive(:bump_downloads_count)
          end

          expect { execute }.to change { upstream.cache_remote_entries.count }.by(1)
          expect(execute).to be_success

          last_cache_entry = upstream.cache_remote_entries.last
          expect(last_cache_entry).to have_attributes(
            relative_path: "/#{path}",
            upstream_etag: etag,
            digest: 'sha256:abc123def456abc123def456abc123def456abc123def456abc123def456abcd'
          )
        end
      end

      context 'with a manifest requested by tag and an etag that is not a digest' do
        let_it_be(:path) { "my/image/manifests/3.23" }
        let(:etag) { 'W/"not-a-digest"' }
        let(:content_sha256) { '9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08' }
        let(:file) do
          UploadedFile.new(
            Tempfile.new('cache_entry').tap { |tempfile| File.write(tempfile, "test\n") }.path,
            sha1: '4e1243bd22c66e76c2ba9eddc1f91394e57f9f83',
            sha256: content_sha256
          )
        end

        it 'stores the digest computed from the manifest content' do
          expect { execute }.to change { upstream.cache_remote_entries.count }.by(1)
          expect(upstream.cache_remote_entries.last.digest).to eq("sha256:#{content_sha256}")
        end
      end

      context 'with a manifest requested by tag and a digest-shaped etag that does not match the content' do
        let_it_be(:path) { "my/image/manifests/3.23" }
        let(:etag) { 'sha256:abc123def456abc123def456abc123def456abc123def456abc123def456abcd' }
        let(:content_sha256) { '9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08' }
        let(:file) do
          UploadedFile.new(
            Tempfile.new('cache_entry').tap { |tempfile| File.write(tempfile, "test\n") }.path,
            sha1: '4e1243bd22c66e76c2ba9eddc1f91394e57f9f83',
            sha256: content_sha256
          )
        end

        it 'prefers the digest computed from the manifest content' do
          execute

          expect(upstream.cache_remote_entries.last.digest).to eq("sha256:#{content_sha256}")
        end
      end

      context 'with blob deduplication' do
        let_it_be(:blob_digest) do
          'sha256:abc123def456abc123def456abc123def456abc123def456abc123def456abcd'
        end

        let_it_be(:existing_blob_entry, freeze: false) do
          create(
            :virtual_registries_container_cache_remote_entry,
            group: upstream.group,
            upstream: upstream,
            relative_path: "/library/alpine/blobs/#{blob_digest}",
            digest: blob_digest
          )
        end

        let(:path) { "library/nginx/blobs/#{blob_digest}" }

        it 'reuses existing blob entry with same digest instead of creating a new one', :sidekiq_inline do
          expect { execute }.to not_change { upstream.cache_remote_entries.count }
            .and change { existing_blob_entry.reload.downloads_count }.by(1)

          expect(execute).to be_success
          expect(execute.payload[:cache_entry]).to eq(existing_blob_entry)
        end

        it 'marks the existing entry as checked', :freeze_time do
          existing_blob_entry.update_column(:upstream_checked_at, 1.year.ago)

          expect { execute }.to change { existing_blob_entry.reload.upstream_checked_at }.to(Time.zone.now)
        end

        context 'with a final-path upload in object storage' do
          let(:location) { ::VirtualRegistries::Cache::EntryUploader.storage_location_identifier }
          let(:remote_id) { "virtual_registries/container/upload-#{SecureRandom.hex(4)}" }
          let(:file) { UploadedFile.new(nil, filename: 'blob', remote_id: remote_id, size: 11, sha1: 'sha1') }
          let(:directory) { fog_connection.directories.new(key: config.remote_directory) }
          let(:config) { ::Gitlab.config.dependency_proxy.object_store }

          let!(:fog_connection) do
            stub_object_storage_uploader(
              config: config, uploader: ::VirtualRegistries::Cache::EntryUploader, direct_upload: true
            )
          end

          let(:upload_exists) do
            -> { directory.files.head(::VirtualRegistries::Cache::EntryUploader.with_bucket_prefix(remote_id)).present? }
          end

          before do
            directory.files.create(key: ::VirtualRegistries::Cache::EntryUploader.with_bucket_prefix(remote_id), body: 'new content') # rubocop:disable Rails/SaveBang -- Fog file, not a model
            ::ObjectStorage::PendingDirectUpload.prepare(location, remote_id)
          end

          it 'deletes the upload and its pending direct upload', :clean_gitlab_redis_shared_state do
            expect { execute }.to change { upload_exists.call }.from(true).to(false)
              .and change { ::ObjectStorage::PendingDirectUpload.exists?(location, remote_id) }.from(true).to(false)

            expect(execute).to be_success
            expect(existing_blob_entry.reload.file.read).not_to eq('new content')
          end

          context 'when the upload has no pending direct upload' do
            before do
              ::ObjectStorage::PendingDirectUpload.complete(location, remote_id)
            end

            it 'leaves the upload alone', :clean_gitlab_redis_shared_state do
              expect { execute }.not_to change { upload_exists.call }
              expect(execute).to be_success
            end
          end

          context 'when the delete fails' do
            before do
              allow_next_instance_of(::ObjectStorage::PendingDirectUpload) do |pending_upload|
                allow(pending_upload).to receive(:delete).and_raise(StandardError, 'boom')
              end
            end

            it 'tracks the error and still succeeds', :clean_gitlab_redis_shared_state do
              expect(Gitlab::ErrorTracking).to receive(:track_exception).with(
                an_instance_of(StandardError),
                upstream_id: upstream.id,
                group_id: upstream.group_id,
                class: described_class.name
              )

              expect(execute).to be_success
              expect(execute.payload[:cache_entry]).to eq(existing_blob_entry)
            end
          end

          context 'when container_virtual_registry_cache_revalidation_fixes is disabled' do
            before do
              stub_feature_flags(container_virtual_registry_cache_revalidation_fixes: false)
            end

            it 'leaves the upload, its pending direct upload, and the entry check time alone',
              :clean_gitlab_redis_shared_state do
              expect { execute }.to not_change { upload_exists.call }
                .and not_change { ::ObjectStorage::PendingDirectUpload.exists?(location, remote_id) }
                .and not_change { existing_blob_entry.reload.upstream_checked_at }

              expect(execute).to be_success
            end
          end
        end
      end

      context 'with manifest deduplication by digest' do
        let_it_be(:manifest_digest) do
          'sha256:abc123def456abc123def456abc123def456abc123def456abc123def456abcd'
        end

        let_it_be(:existing_manifest_entry, freeze: false) do
          create(
            :virtual_registries_container_cache_remote_entry,
            group: upstream.group,
            upstream: upstream,
            relative_path: "/library/alpine/manifests/#{manifest_digest}",
            digest: manifest_digest
          )
        end

        let(:path) { "library/nginx/manifests/#{manifest_digest}" }

        it 'reuses existing manifest entry with same digest instead of creating a new one', :sidekiq_inline do
          expect { execute }.to not_change { upstream.cache_remote_entries.count }
            .and change { existing_manifest_entry.reload.downloads_count }.by(1)

          expect(execute).to be_success
          expect(execute.payload[:cache_entry]).to eq(existing_manifest_entry)
        end

        context 'when the entry with the digest is a tag entry' do
          before do
            existing_manifest_entry.update_columns(
              relative_path: '/library/alpine/manifests/latest',
              upstream_checked_at: 1.year.ago
            )
          end

          it 'reuses the entry without marking it as checked' do
            expect { execute }.not_to change { existing_manifest_entry.reload.upstream_checked_at }

            expect(execute.payload[:cache_entry]).to eq(existing_manifest_entry)
          end
        end
      end

      context 'with manifest by tag (no deduplication)' do
        let_it_be(:tag_path) { "library/alpine/manifests/latest" }
        let_it_be(:existing_tag_entry, freeze: false) do
          create(
            :virtual_registries_container_cache_remote_entry,
            group: upstream.group,
            upstream: upstream,
            relative_path: "/#{tag_path}"
          )
        end

        let(:path) { "library/nginx/manifests/latest" }

        it 'creates a new entry for tag-based manifest requests' do
          expect { execute }.to change { upstream.cache_remote_entries.count }.by(1)

          expect(execute).to be_success
          expect(execute.payload[:cache_entry]).not_to eq(existing_tag_entry)
        end
      end

      context 'with a blank etag' do
        let_it_be(:path) { "my/image/manifests/3.23" }
        let(:etag) { nil }

        it 'skips digest extraction from etag and creates entry without digest' do
          expect { execute }.to change { upstream.cache_remote_entries.count }.by(1)
          expect(execute).to be_success

          expect(upstream.cache_remote_entries.last).to have_attributes(
            relative_path: "/#{path}",
            digest: nil
          )
        end
      end

      context 'with a blob path without a valid digest' do
        let(:path) { "library/nginx/blobs/not-a-digest" }

        it 'skips deduplication and creates a new entry' do
          expect { execute }.to change { upstream.cache_remote_entries.count }.by(1)
          expect(execute).to be_success

          expect(upstream.cache_remote_entries.last).to have_attributes(
            relative_path: "/#{path}",
            digest: nil
          )
        end
      end
    end

    context 'with a User' do
      it_behaves_like 'returning a service response success response'
    end

    context 'with a temp upload from object storage' do
      include ExclusiveLeaseHelpers

      let(:path) { 'my/image/manifests/latest' }
      let(:config) { ::Gitlab.config.dependency_proxy.object_store }
      let(:directory) { fog_connection.directories.new(key: config.remote_directory) }
      let(:remote_id) { 'refetched' }
      let(:temp_path) { "#{ObjectStorage::TMP_UPLOAD_PATH}/#{remote_id}" }
      let(:new_sha1) { 'ca527369d9e8c1e081558bd92f90f65c4eb77e21' }
      let(:new_sha256) { 'fe32608c9ef5b6cf7e3f946480253ff76f24f4ec0678f3d0f07f9844cbff9601' }
      let(:file) do
        UploadedFile.new(nil, filename: 'file', remote_id: remote_id, size: 11, sha1: new_sha1, sha256: new_sha256)
      end

      let(:original_bytes) { File.binread(Rails.root.join('spec/fixtures/bfg_object_map.txt')) }

      let!(:fog_connection) do
        stub_object_storage_uploader(
          config: config, uploader: ::VirtualRegistries::Cache::EntryUploader, direct_upload: true
        )
      end

      before do
        directory.files.create(key: temp_path, body: 'new content') # rubocop:disable Rails/SaveBang -- Fog file, not a model
      end

      context 'with an existing cache entry' do
        let!(:cache_entry) do
          create(
            :virtual_registries_container_cache_remote_entry,
            upstream: upstream,
            relative_path: "/#{path}",
            file_store: ObjectStorage::Store::REMOTE
          )
        end

        let(:object_storage_key) { cache_entry.object_storage_key }

        it 'copies the upload onto the entry key, then updates the loaded row' do
          expect(Gitlab::AppJsonLogger).to receive(:info).with(
            hash_including(message: 'Copied refetched container virtual registry cache entry', size: 11)
          )
          expect(::VirtualRegistries::Container::Cache::Remote::Entry).not_to receive(:create_or_update_by!)

          expect(execute).to be_success
          expect(execute.payload[:cache_entry]).to eq(cache_entry)
          expect(execute.payload[:cache_entry].file.path).not_to include(ObjectStorage::TMP_UPLOAD_PATH)
          expect(cache_entry.reload).to have_attributes(
            object_storage_key: object_storage_key,
            file_sha1: new_sha1,
            digest: "sha256:#{new_sha256}"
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
            allow_next_found_instance_of(::VirtualRegistries::Container::Cache::Remote::Entry) do |entry|
              allow(entry).to receive(:validate!).and_raise(ActiveRecord::RecordInvalid)
            end
          end

          it 'returns an error without copying' do
            expect(execute).to be_error
            expect(cache_entry.reload).to have_attributes(
              file_sha1: '4e1243bd22c66e76c2ba9eddc1f91394e57f9f83',
              status: 'default'
            )
            expect(directory.files.get(object_storage_key)&.body).to eq(original_bytes)
          end
        end

        context 'when the row update fails after the copy' do
          before do
            allow_next_found_instance_of(::VirtualRegistries::Container::Cache::Remote::Entry) do |entry|
              allow(entry).to receive(:save!).and_raise(ActiveRecord::RecordNotSaved)
            end
          end

          it 'returns an error and takes the entry out of the cache' do
            expect(execute).to be_error
            expect(directory.files.get(object_storage_key)&.body).to eq('new content')
            expect(cache_entry.reload).to have_attributes(
              file_sha1: '4e1243bd22c66e76c2ba9eddc1f91394e57f9f83',
              status: 'pending_destruction'
            )
            expect(upstream.default_cache_entries.find_by_relative_path("/#{path}")).to be_nil
          end
        end

        context 'when another refetch holds the lease' do
          before do
            stub_exclusive_lease_taken
          end

          it 'skips the refetch without copying' do
            expect(Gitlab::AppJsonLogger).to receive(:info).with(
              hash_including(message: 'Skipped concurrent container virtual registry cache entry refetch')
            )
            expect(::Gitlab::ErrorTracking).not_to receive(:track_exception)

            expect(execute).to be_success
            expect(directory.files.get(object_storage_key)&.body).to eq(original_bytes)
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
            expect(directory.files.get(object_storage_key)&.body).to eq(original_bytes)
            expect(cache_entry.reload.upstream_etag).to eq(etag)
          end

          context 'when the row update fails' do
            before do
              allow_next_found_instance_of(::VirtualRegistries::Container::Cache::Remote::Entry) do |entry|
                allow(entry).to receive(:save!).and_raise(ActiveRecord::RecordNotSaved)
              end
            end

            it 'returns an error and keeps the entry in the cache' do
              expect(execute).to be_error
              expect(cache_entry.reload).to have_attributes(status: 'default')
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
            expect(directory.files.get(object_storage_key)&.body).to eq(original_bytes)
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
          let(:file) do
            UploadedFile.new(
              Tempfile.new(etag).tap { |tempfile| File.write(tempfile, "test\n") }.path,
              sha1: new_sha1
            )
          end

          it 'stores the uploaded file instead of copying the temp upload' do
            expect(execute).to be_success
            expect(directory.files.get(object_storage_key)&.body).to eq("test\n")
          end
        end

        context 'with a user without permission' do
          let(:user) { create(:user) }

          it 'returns an error without copying' do
            expect(execute).to eq(described_class::ERRORS[:unauthorized])
            expect(directory.files.get(object_storage_key)&.body).to eq(original_bytes)
          end
        end
      end

      context 'with a blob that has an entry with the same digest' do
        let(:blob_digest) { 'sha256:abc123def456abc123def456abc123def456abc123def456abc123def456abcd' }
        let(:path) { "my/image/blobs/#{blob_digest}" }
        let!(:cache_entry) do
          create(
            :virtual_registries_container_cache_remote_entry,
            upstream: upstream,
            relative_path: "/#{path}",
            file_store: ObjectStorage::Store::REMOTE
          )
        end

        it 'reuses the entry without copying' do
          expect(execute).to be_success
          expect(execute.payload[:cache_entry]).to eq(cache_entry)
          expect(directory.files.get(cache_entry.object_storage_key)&.body).to eq(original_bytes)
        end
      end

      context 'when container_virtual_registry_refetch_overwrite is disabled' do
        before do
          stub_feature_flags(container_virtual_registry_refetch_overwrite: false)
        end

        # Only an authorize with the flag on hands out a temp upload, so the flag was turned off mid-refetch.
        it 'still takes the refetch path, not create_or_update_by!' do
          expect(::VirtualRegistries::Container::Cache::Remote::Entry).not_to receive(:create_or_update_by!)

          expect(execute).to eq(described_class::ENTRY_REMOVED_ERROR)
          expect(upstream.cache_remote_entries).to be_empty
        end
      end

      context 'with no existing cache entry' do
        it 'returns an error without copying or creating a row' do
          expect(execute).to eq(described_class::ENTRY_REMOVED_ERROR)
          expect(upstream.cache_remote_entries).to be_empty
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
          expect { execute }.to change { upstream.cache_remote_entries.count }.by(1)
          expect(execute).to be_success
          expect(upstream.cache_remote_entries.last).to have_attributes(object_storage_key: object_storage_key)
          expect(ObjectStorage::PendingDirectUpload.exists?(uploader.storage_location_identifier, remote_id))
            .to be(false)
        end

        context 'when container_virtual_registry_refetch_overwrite is disabled' do
          before do
            stub_feature_flags(container_virtual_registry_refetch_overwrite: false)
          end

          it 'creates the entry on the authorized key like master' do
            expect(::VirtualRegistries::Container::Cache::Remote::Entry)
              .to receive(:create_or_update_by!).and_call_original

            expect { execute }.to change { upstream.cache_remote_entries.count }.by(1)
            expect(upstream.cache_remote_entries.last).to have_attributes(object_storage_key: object_storage_key)
            expect(upstream.cache_remote_entries.last.file.exists?).to be(true)
          end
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
        UploadedFile.new(Tempfile.new('cache_entry').path, sha1: 'da39a3ee5e6b4b0d3255bfef95601890afd80709')
      end

      it 'does not create a cache entry' do
        expect { execute }.not_to change { upstream.cache_remote_entries.count }

        is_expected.to eq(described_class::ERRORS[:file_empty])
      end
    end

    context 'with no upstream' do
      let_it_be(:upstream) { nil }

      it { is_expected.to eq(described_class::ERRORS[:unauthorized]) }
    end

    context 'with no user' do
      let(:user) { nil }

      it { is_expected.to eq(described_class::ERRORS[:unauthorized]) }
    end
  end
end
