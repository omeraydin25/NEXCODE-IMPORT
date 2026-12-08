# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Import::Sync::Repositories::WorkItems::ReconcileObjectService,
  :use_clean_rails_memory_store_caching, feature_category: :importers do
  let(:repository) { create(:import_sync_repository, :oauth) }
  let(:project) { repository.project }
  let(:client) { instance_double(Gitlab::GithubImport::Client) }
  let(:fence) { instance_spy(Import::Sync::Repositories::ApplicationLease::Context) }
  let(:provider_updated_at) { Time.zone.parse('2026-08-25 12:00:00') }
  let(:issue_counter_cache_keys) do
    issue_count_service = Projects::OpenIssuesCountService.new(project)
    work_item_count_service = Projects::OpenWorkItemsCountService.new(project)

    [
      issue_count_service.public_count_cache_key,
      issue_count_service.total_count_cache_key,
      work_item_count_service.public_count_cache_key,
      work_item_count_service.total_count_cache_key
    ]
  end

  let(:merge_request_counter_cache_key) { Projects::OpenMergeRequestsCountService.new(project).cache_key }
  let(:representation) do
    instance_double(
      Gitlab::GithubImport::Representation::Issue,
      iid: 42,
      milestone_number: nil,
      updated_at: provider_updated_at
    )
  end

  let(:import_attributes) do
    {
      iid: 42,
      title: 'Current GitHub title',
      state_id: Issue.available_states[:closed],
      updated_at: provider_updated_at,
      imported_from: Import::HasImportSource::IMPORT_SOURCES[:github]
    }
  end

  let(:importer) do
    instance_double(
      Gitlab::GithubImport::Importer::IssueImporter,
      import_attributes: import_attributes,
      push_placeholder_references: nil
    )
  end

  let(:logger) { Gitlab::GithubImport::Logger }

  subject(:service) do
    described_class.new(repository, client: client, verify_fence: -> { fence.verify! })
  end

  before do
    allow(Gitlab::GithubImport::Importer::IssueImporter).to receive(:new).and_return(importer)
    allow(client).to receive(:web_endpoint).and_return('https://github.com')
  end

  def map_record(record, kind:, provider_object_xid:, provider_updated_at: nil, column: nil)
    column ||= { issue: :issue, pull_request: :merge_request }.fetch(kind, :note)

    create(
      :import_sync_external_object,
      repository: repository,
      kind: kind,
      provider_object_xid: provider_object_xid,
      provider_updated_at: provider_updated_at || (self.provider_updated_at - 1.day),
      issue: nil,
      column => record
    )
  end

  def mapping_for(kind, xid)
    Import::Sync::ExternalObject.for_provider(repository: repository, kind: kind, provider_object_xid: xid)
  end

  def lose_lease_on_fence_check(check_number)
    fence_checks = 0
    allow(fence).to receive(:verify!) do
      fence_checks += 1
      raise Import::Sync::Repositories::ApplicationLease::LostLeaseError, 'lost' if fence_checks == check_number
    end
  end

  it 'rejects a provider object without a positive id' do
    expect do
      service.execute(kind: :issue, provider_object: { id: 0 }, representation: representation)
    end.to raise_error(Import::Sync::Errors::ProviderObjectError, /identity/)
  end

  it 'rejects a provider object without a usable update time' do
    [nil, 123].each do |updated_at|
      allow(representation).to receive(:updated_at).and_return(updated_at)

      expect do
        service.execute(kind: :issue, provider_object: { id: 7001 }, representation: representation)
      end.to raise_error(Import::Sync::Errors::ProviderObjectError, /update time/)
    end
  end

  it 'updates a mapped issue and refreshes its mapping' do
    issue = create(:issue, project: project, iid: 42, title: 'Initial title', state: :opened, imported_from: :github)
    map_record(issue, kind: :issue, provider_object_xid: 7001)
    issue_counter_cache_keys.each { |key| Rails.cache.write(key, 17) }

    result = service.execute(kind: :issue, provider_object: { id: 7001 }, representation: representation)

    expect(result).to eq(issue)
    expect(issue.reload).to have_attributes(title: 'Current GitHub title', state: 'closed')
    expect(importer).not_to have_received(:push_placeholder_references)
    expect(mapping_for(:issue, 7001)).to have_attributes(local_record: issue, provider_updated_at: provider_updated_at)
    expect(fence).to have_received(:verify!).twice
    expect(issue_counter_cache_keys.map { |key| Rails.cache.read(key) }).to all(be_nil)
  end

  it 'preserves issue counter caches for a title-only update' do
    issue = create(:issue, project: project, iid: 42, title: 'Initial title', state: :closed, imported_from: :github)
    map_record(issue, kind: :issue, provider_object_xid: 7001)
    issue_counter_cache_keys.each { |key| Rails.cache.write(key, 17) }

    service.execute(kind: :issue, provider_object: { id: 7001 }, representation: representation)

    expect(issue.reload).to have_attributes(title: 'Current GitHub title', state: 'closed')
    expect(issue_counter_cache_keys.map { |key| Rails.cache.read(key) }).to all(eq(17))
  end

  it 'pushes placeholder references only when an assignee was added' do
    issue = create(:issue, project: project, iid: 42, title: 'Initial title', state: :closed, imported_from: :github)
    map_record(issue, kind: :issue, provider_object_xid: 7001)
    assignee = create(:user)
    allow(importer).to receive(:import_attributes).and_return(import_attributes.merge(assignee_ids: [assignee.id]))

    service.execute(kind: :issue, provider_object: { id: 7001 }, representation: representation)

    expect(issue.reload.assignee_ids).to eq([assignee.id])
    expect(importer).to have_received(:push_placeholder_references).with(issue)
  end

  it 'clears the milestone when GitHub has none' do
    milestone = create(:milestone, project: project)
    issue = create(:issue, project: project, iid: 42, milestone: milestone, imported_from: :github)
    map_record(issue, kind: :issue, provider_object_xid: 7001)
    allow(importer).to receive(:import_attributes).and_return(import_attributes.merge(milestone_id: nil))

    service.execute(kind: :issue, provider_object: { id: 7001 }, representation: representation)

    expect(issue.reload.milestone).to be_nil
  end

  context 'with GitHub labels', :clean_gitlab_redis_shared_state do
    let(:issue) { create(:issue, project: project, iid: 42, imported_from: :github) }

    before do
      map_record(issue, kind: :issue, provider_object_xid: 7001)
    end

    def execute_with(labels)
      service.execute(kind: :issue, provider_object: { id: 7001, labels: labels }, representation: representation)
    end

    it 'adds a label added on GitHub' do
      label = create(:label, project: project, title: 'bug')

      execute_with([{ name: 'bug', color: 'fc2929' }])

      expect(issue.reload.labels).to contain_exactly(label)
    end

    it 'removes a label removed on GitHub' do
      kept_label = create(:label, project: project, title: 'bug')
      removed_label = create(:label, project: project, title: 'wontfix')
      issue.update!(labels: [kept_label, removed_label])

      execute_with([{ name: 'bug', color: 'fc2929' }])

      expect(issue.reload.labels).to contain_exactly(kept_label)
    end

    it 'removes every label when GitHub has none' do
      issue.update!(labels: [create(:label, project: project, title: 'bug')])

      execute_with([])

      expect(issue.reload.labels).to be_empty
    end

    it 'leaves the labels alone when the GitHub object has no labels key' do
      label = create(:label, project: project, title: 'bug')
      issue.update!(labels: [label])

      service.execute(kind: :issue, provider_object: { id: 7001 }, representation: representation)

      expect(issue.reload.labels).to contain_exactly(label)
    end

    it 'creates a label created on GitHub after the import and adds it' do
      execute_with([{ name: 'new feature', color: 'fc2929' }])

      expect(issue.reload.labels).to contain_exactly(
        have_attributes(title: 'new feature', color: ::Gitlab::Color.of('#fc2929'), project: project)
      )
    end

    it 'recreates a label deleted in GitLab after the import' do
      create(:label, project: project, title: 'bug').destroy!

      execute_with([{ name: 'bug', color: 'fc2929' }])

      expect(issue.reload.labels).to contain_exactly(have_attributes(title: 'bug'))
    end

    it 'skips a label GitLab cannot save and applies the rest of the update', :aggregate_failures do
      allow(logger).to receive(:warn)

      execute_with([{ name: 'bug', color: 'not a color' }, { name: 'new feature', color: 'fc2929' }])

      expect(issue.reload).to have_attributes(title: 'Current GitHub title')
      expect(issue.labels).to contain_exactly(have_attributes(title: 'new feature'))
      expect(mapping_for(:issue, 7001).provider_updated_at).to be_like_time(provider_updated_at)
      expect(logger).to have_received(:warn).with(
        hash_including(message: 'skipping invalid GitHub label or milestone', object_type: 'Label')
      )
    end

    it 'tries to save a label GitLab cannot save only once per run' do
      allow(logger).to receive(:warn)

      execute_with([{ name: 'bug', color: 'not a color' }])
      allow(representation).to receive(:updated_at).and_return(provider_updated_at + 1.minute)
      execute_with([{ name: 'bug', color: 'not a color' }])

      expect(logger).to have_received(:warn)
        .with(hash_including(message: 'skipping invalid GitHub label or milestone')).once
    end

    it 'creates no label for a provider version that is already applied' do
      Import::Sync::ExternalObject.for_local_record(repository: repository, local_record: issue)
        .update!(provider_updated_at: provider_updated_at)

      expect { execute_with([{ name: 'new feature', color: 'fc2929' }]) }.not_to change { project.labels.count }
    end
  end

  context 'with the GitHub issue importer', :clean_gitlab_redis_shared_state do
    let(:milestone_payload) do
      {
        number: 9,
        title: 'Version 2',
        description: 'Next release',
        state: 'open',
        due_on: nil,
        created_at: provider_updated_at - 1.hour,
        updated_at: provider_updated_at - 1.hour
      }
    end

    def github_issue(milestone: nil, labels: [])
      {
        id: 7001,
        number: 42,
        title: 'Current GitHub title',
        body: 'Body',
        state: 'open',
        milestone: milestone,
        assignees: [],
        labels: labels,
        user: nil,
        created_at: provider_updated_at - 1.day,
        updated_at: provider_updated_at,
        pull_request: nil
      }
    end

    def execute_with(provider_object)
      service.execute(
        kind: :issue,
        provider_object: provider_object,
        representation: Gitlab::GithubImport::Representation::Issue.from_api_response(
          provider_object,
          { work_item_type_id: build(:work_item_system_defined_type, :issue).id }
        )
      )
    end

    before do
      allow(client).to receive(:web_endpoint).and_return('https://github.com/')
      allow(Gitlab::GithubImport::Importer::IssueImporter).to receive(:new).and_call_original
    end

    context 'with a mapped issue' do
      let(:current_milestone) { create(:milestone, project: project, iid: 1) }
      let(:issue) { create(:issue, project: project, iid: 42, milestone: current_milestone, imported_from: :github) }

      before do
        map_record(issue, kind: :issue, provider_object_xid: 7001)
      end

      it 'creates a milestone created on GitHub after the import and moves the issue to it' do
        execute_with(github_issue(milestone: milestone_payload))

        expect(issue.reload.milestone).to have_attributes(iid: 9, title: 'Version 2', state: 'active', project: project)
      end

      it 'moves the issue to a milestone that already exists' do
        milestone = create(:milestone, project: project, iid: 9)

        expect { execute_with(github_issue(milestone: milestone_payload)) }.not_to change { project.milestones.count }
        expect(issue.reload.milestone).to eq(milestone)
      end

      it 'keeps the current milestone when GitLab cannot save the GitHub milestone', :aggregate_failures do
        allow(logger).to receive(:warn)

        execute_with(github_issue(milestone: milestone_payload.merge(title: nil)))

        expect(issue.reload).to have_attributes(title: 'Current GitHub title', milestone: current_milestone)
        expect(mapping_for(:issue, 7001).provider_updated_at).to be_like_time(provider_updated_at)
        expect(logger).to have_received(:warn).with(hash_including(object_type: 'Milestone'))
      end
    end

    it 'applies new labels and a new milestone to an issue it creates' do
      execute_with(github_issue(milestone: milestone_payload, labels: [{ name: 'new feature', color: 'fc2929' }]))

      expect(project.issues.find_by_iid(42)).to have_attributes(
        labels: contain_exactly(have_attributes(title: 'new feature')),
        milestone: have_attributes(iid: 9, title: 'Version 2')
      )
    end
  end

  it 'ignores a provider version older than its durable mapping' do
    issue = create(:issue, project: project, iid: 42, title: 'Newer title', imported_from: :github)
    map_record(issue, kind: :issue, provider_object_xid: 7001, provider_updated_at: provider_updated_at + 1.minute)

    result = service.execute(kind: :issue, provider_object: { id: 7001 }, representation: representation)

    expect(result).to eq(issue)
    expect(issue.reload.title).to eq('Newer title')
    expect(importer).not_to have_received(:push_placeholder_references)
    expect(fence).not_to have_received(:verify!)
  end

  it 'leaves a record alone when its mapping already has this provider version, even if attributes differ' do
    issue = create(:issue, project: project, iid: 42, title: 'Rewritten after import', state: :closed,
      imported_from: :github)
    mapping = map_record(issue, kind: :issue, provider_object_xid: 7001, provider_updated_at: provider_updated_at)

    expect do
      service.execute(kind: :issue, provider_object: { id: 7001 }, representation: representation)
    end.not_to change { issue.reload.updated_at }

    expect(issue.title).to eq('Rewritten after import')
    expect(importer).not_to have_received(:push_placeholder_references)
    expect(mapping.reload.provider_updated_at).to be_like_time(provider_updated_at)
    expect(fence).not_to have_received(:verify!)
  end

  it 'does not rewrite attachment links when the attachments stage is disabled' do
    issue = create(:issue, project: project, iid: 42, title: 'Initial title', state: :closed, imported_from: :github)
    map_record(issue, kind: :issue, provider_object_xid: 7001)
    expect(Gitlab::GithubImport::Importer::NoteAttachmentsImporter).not_to receive(:new)

    service.execute(kind: :issue, provider_object: { id: 7001 }, representation: representation)
  end

  context 'when the attachments stage is enabled' do
    let(:attachments_importer) do
      instance_double(Gitlab::GithubImport::Importer::NoteAttachmentsImporter, execute: nil)
    end

    before do
      project.build_or_assign_import_data(data: { 'optional_stages' => { 'attachments_import' => true } }).save!
      allow(Gitlab::GithubImport::Importer::NoteAttachmentsImporter).to receive(:new).and_return(attachments_importer)
    end

    it 'rewrites attachment links after updating a mapped record' do
      issue = create(:issue, project: project, iid: 42, title: 'Initial title', state: :closed, imported_from: :github)
      map_record(issue, kind: :issue, provider_object_xid: 7001)

      service.execute(kind: :issue, provider_object: { id: 7001 }, representation: representation)

      expect(Gitlab::GithubImport::Importer::NoteAttachmentsImporter).to have_received(:new).with(
        an_object_having_attributes(record_type: 'Issue', record_db_id: issue.id), project, client,
        reuse_upload: nil, record_upload: an_instance_of(Proc)
      )
      expect(attachments_importer).to have_received(:execute)
    end

    it 'rewrites attachment links after creating a record' do
      allow(importer).to receive(:execute) { create(:issue, project: project, iid: 42, imported_from: :github) }

      service.execute(kind: :issue, provider_object: { id: 7001 }, representation: representation)

      expect(attachments_importer).to have_received(:execute)
    end

    it 'leaves attachments alone for a record whose provider version is already applied' do
      issue = create(:issue, project: project, iid: 42, title: 'Current GitHub title', state: :closed,
        updated_at: provider_updated_at, imported_from: :github)
      map_record(issue, kind: :issue, provider_object_xid: 7001, provider_updated_at: provider_updated_at)

      service.execute(kind: :issue, provider_object: { id: 7001 }, representation: representation)

      expect(attachments_importer).not_to have_received(:execute)
    end
  end

  shared_examples 'a sync pass that reuses attachment uploads' do
    let(:asset_url) { 'https://github.com/user-attachments/assets/2d4b9a41-6f3c-4c1e-9b8e-0b7f1e6a3c11' }
    let(:new_asset_url) { 'https://github.com/user-attachments/assets/8e5a7d02-1c9b-4f6e-a3d4-5c2b9f8e7a22' }
    let(:asset_filename) { File.basename(asset_url) }

    before do
      project.update!(import_source: 'octo/repo')
      project.build_or_assign_import_data(data: { 'optional_stages' => { 'attachments_import' => true } }).save!
      allow(client).to receive_message_chain(:octokit, :access_token).and_return('token')
      allow(Gitlab::GithubImport::AttachmentsDownloader).to receive(:new).and_call_original
    end

    def attachment_file(filename)
      path = File.join(Dir.mktmpdir, filename)
      File.write(path, 'attachment')
      File.new(path)
    end

    def upload_link(filename)
      File.open(attachment_file(filename), 'rb') { |f| UploadService.new(project, f, FileUploader).execute }.to_h[:url]
    end

    def stub_download(url)
      downloader = instance_double(
        Gitlab::GithubImport::AttachmentsDownloader, perform: attachment_file(File.basename(url)), delete: nil
      )
      allow(Gitlab::GithubImport::AttachmentsDownloader).to receive(:new)
        .with(url, options: anything, web_endpoint: 'https://github.com').and_return(downloader)
      downloader
    end

    def synced_text
      record.reload.public_send(text_column)
    end

    def mapped_upload_link(url)
      link = upload_link(File.basename(url))
      Import::Sync::AttachmentUpload.record(repository: repository, url: url, upload: Upload.last)
      link
    end

    def mapped_upload_id(url)
      Import::Sync::AttachmentUpload.upload_ids_by_digest(repository: repository, urls: [url]).each_value.first
    end

    it 'reuses the mapped upload after a text-only edit' do
      link = mapped_upload_link(asset_url)

      expect { sync("![shot](#{asset_url}) edited") }.not_to change { Upload.count }
      expect(synced_text).to eq("![shot](#{link}) edited")
    end

    it 'reuses the upload the initial import recorded' do
      stages = { 'attachments_import' => true, 'continuous_sync' => true }
      project.import_data.update!(data: { 'optional_stages' => stages })
      record.update_column(text_column, "![shot](#{asset_url})")
      stub_download(asset_url)
      Gitlab::GithubImport::Importer::NoteAttachmentsImporter.new(
        Gitlab::GithubImport::Representation::NoteText.from_db_record(record.reload), project, client
      ).execute
      imported_text = synced_text
      expect(mapped_upload_id(asset_url)).to eq(Upload.last.id)
      repository.update!(authority_state: :provider_canonical)

      expect { sync("![shot](#{asset_url})") }.not_to change { Upload.count }
      expect(synced_text).to eq(imported_text)
    end

    it 'reuses the mapped upload after a metadata-only update' do
      link = mapped_upload_link(asset_url)
      record.update_column(text_column, "![shot](#{link})")

      expect { sync("![shot](#{asset_url})") }.not_to change { Upload.count }
      expect(synced_text).to eq("![shot](#{link})")
    end

    it 'downloads a new attachment, records its mapping, and reuses the mapped one' do
      link = mapped_upload_link(asset_url)
      downloader = stub_download(new_asset_url)

      expect { sync("![shot](#{asset_url}) ![new](#{new_asset_url})") }
        .to change { Upload.count }.by(1)
        .and change { Import::Sync::AttachmentUpload.count }.by(1)
      expect(downloader).to have_received(:perform)
      new_link = %r{/uploads/\h{32}/#{File.basename(new_asset_url)}}
      expect(synced_text).to match(/\A!\[shot\]\(#{Regexp.escape(link)}\) !\[new\]\(#{new_link}\)\z/)
      expect(mapped_upload_id(new_asset_url)).to eq(Upload.last.id)
    end

    it 'keeps each upload for two attachment URLs with the same filename' do
      first_url = 'https://github.com/user-attachments/files/1/report.pdf'
      second_url = 'https://github.com/user-attachments/files/2/report.pdf'
      first_link = mapped_upload_link(first_url)
      second_link = mapped_upload_link(second_url)

      expect { sync("[a](#{first_url}) [b](#{second_url})") }.not_to change { Upload.count }
      expect(synced_text).to eq("[a](#{first_link}) [b](#{second_link})")
    end

    it 'downloads the attachment and records a new mapping when the mapped upload was deleted' do
      link = mapped_upload_link(asset_url)
      Upload.last.destroy!
      downloader = stub_download(asset_url)

      expect { sync("![shot](#{asset_url}) edited") }.to change { Upload.count }.by(1)
      expect(downloader).to have_received(:perform)
      expect(synced_text).to match(%r{\A!\[shot\]\(/uploads/\h{32}/#{asset_filename}\) edited\z})
      expect(synced_text).not_to include(link)
      expect(mapped_upload_id(asset_url)).to eq(Upload.last.id)
    end

    it 'downloads the attachment and updates the mapping when the stored file no longer exists' do
      link = mapped_upload_link(asset_url)
      FileUtils.rm(Upload.last.absolute_path)
      downloader = stub_download(asset_url)

      expect { sync("![shot](#{asset_url})") }.to change { Upload.count }.by(1)
      expect(downloader).to have_received(:perform)
      expect(synced_text).not_to include(link)
      expect(mapped_upload_id(asset_url)).to eq(Upload.last.id)
    end

    it 'downloads the attachment and updates the mapping when the remote object no longer exists' do
      stub_uploads_object_storage(FileUploader)
      link = upload_link(File.basename(asset_url))
      Upload.last.retrieve_uploader.migrate!(ObjectStorage::Store::REMOTE)
      upload = Upload.last
      expect(upload.store).to eq(ObjectStorage::Store::REMOTE)
      Import::Sync::AttachmentUpload.record(repository: repository, url: asset_url, upload: upload)
      upload.retrieve_uploader.file.delete
      downloader = stub_download(asset_url)

      expect { sync("![shot](#{asset_url})") }.to change { Upload.count }.by(1)
      expect(downloader).to have_received(:perform)
      expect(synced_text).not_to include(link)
      expect(mapped_upload_id(asset_url)).to eq(Upload.last.id)
    end

    it 'reuses the mapped upload for two variants of one URL in the same text' do
      link = mapped_upload_link(asset_url)

      expect { sync("![a](#{asset_url}?jwt=1) ![b](#{asset_url}#b)") }.not_to change { Upload.count }
      expect(synced_text).to eq("![a](#{link}) ![b](#{link})")
    end

    it 'links the downloaded attachment when writing its mapping fails' do
      allow(Import::Sync::AttachmentUpload).to receive(:upsert).and_raise(ActiveRecord::StatementInvalid)
      allow(Gitlab::ErrorTracking).to receive(:track_exception)
      stub_download(asset_url)

      expect { sync("![shot](#{asset_url})") }.to change { Upload.count }.by(1)
      expect(synced_text).to match(%r{\A!\[shot\]\(/uploads/\h{32}/#{asset_filename}\)\z})
      expect(Gitlab::ErrorTracking).to have_received(:track_exception)
        .with(an_instance_of(ActiveRecord::StatementInvalid), project_id: project.id,
          import_sync_repository_id: repository.id)
    end

    it 'downloads the attachment when the mapping points at an upload of another uploader' do
      link = mapped_upload_link(asset_url)
      Upload.last.update_column(:uploader, 'AvatarUploader')
      downloader = stub_download(asset_url)

      expect { sync("![shot](#{asset_url})") }.to change { Upload.count }.by(1)
      expect(downloader).to have_received(:perform)
      expect(synced_text).not_to include(link)
      expect(mapped_upload_id(asset_url)).to eq(Upload.last.id)
    end

    it 'downloads the attachment when the mapping points at a FileUploader upload of another project' do
      mapped_upload_link(asset_url)
      # The file stays where this project's uploader looks, so only the project scope can exclude the upload.
      Upload.last.update_column(:model_id, create(:project).id)
      downloader = stub_download(asset_url)

      expect { sync("![shot](#{asset_url})") }.to change { Upload.count }.by(1)
      expect(downloader).to have_received(:perform)
      expect(mapped_upload_id(asset_url)).to eq(Upload.last.id)
    end

    it 'runs the same number of queries for one and three mapped attachments' do
      urls = [asset_url, new_asset_url, 'https://github.com/user-attachments/assets/3c7e1f20-9a4d-4b8e-8f5a-6d2c0b1e9a33']
      urls.each { |url| mapped_upload_link(url) }
      # The first pass also writes one-time changes to the record, so it runs before counting.
      sync("![shot](#{asset_url}) warm-up")

      one = count_sync_queries("![shot](#{asset_url}) edited")
      three = count_sync_queries(urls.map { |url| "![shot](#{url})" }.join(' '))

      expect(three).to eq(one)
    end

    def count_sync_queries(text)
      # A pass at the mapping's provider version returns before any attachment work.
      Import::Sync::ExternalObject.where(import_sync_repository_id: repository.id).update_all(provider_updated_at: nil)
      ActiveRecord::QueryRecorder.new { sync(text) }.count
    end
  end

  context 'when reusing attachment uploads of an issue' do
    let(:record) { create(:issue, project: project, iid: 42, imported_from: :github) }
    let(:text_column) { :description }

    before do
      map_record(record, kind: :issue, provider_object_xid: 7001)
    end

    def sync(text)
      allow(importer).to receive(:import_attributes).and_return(import_attributes.merge(description: text))
      service.execute(kind: :issue, provider_object: { id: 7001 }, representation: representation)
    end

    it_behaves_like 'a sync pass that reuses attachment uploads' do
      it 'downloads an attachment used by two issues once' do
        other_issue = create(:issue, project: project, iid: 43, imported_from: :github)
        map_record(other_issue, kind: :issue, provider_object_xid: 7002)
        downloader = stub_download(asset_url)
        text = "![shot](#{asset_url})"

        expect do
          sync(text)
          allow(representation).to receive(:iid).and_return(43)
          allow(importer).to receive(:import_attributes).and_return(import_attributes.merge(iid: 43, description: text))
          service.execute(kind: :issue, provider_object: { id: 7002 }, representation: representation)
        end.to change { Upload.count }.by(1)
        expect(downloader).to have_received(:perform).once
        expect(other_issue.reload.description).to eq(synced_text)
      end
    end
  end

  describe '#provider_version_applied?' do
    let(:issue) { create(:issue, project: project, iid: 42, imported_from: :github) }

    def provider_version_applied?
      service.provider_version_applied?(kind: :issue, provider_object: { id: 7001 }, representation: representation)
    end

    it 'is false without a mapping' do
      expect(provider_version_applied?).to be(false)
    end

    it 'is false when the mapping is older than the provider version' do
      map_record(issue, kind: :issue, provider_object_xid: 7001, provider_updated_at: provider_updated_at - 1.minute)

      expect(provider_version_applied?).to be(false)
    end

    it 'is true when the mapping is at or past the provider version' do
      mapping = map_record(issue, kind: :issue, provider_object_xid: 7001, provider_updated_at: provider_updated_at)

      expect(provider_version_applied?).to be(true)

      mapping.update!(provider_updated_at: provider_updated_at + 1.minute)

      expect(provider_version_applied?).to be(true)
    end
  end

  describe '#listed_pull_request_applied?' do
    let(:merge_request) { create(:merge_request, source_project: project, iid: 5, imported_from: :github) }
    let(:provider_issue) { { id: 102, number: 5, updated_at: provider_updated_at, pull_request: { url: 'redacted' } } }

    subject(:listed_pull_request_applied?) { service.listed_pull_request_applied?(provider_issue) }

    it 'is false without a merge request for the pull request number' do
      expect(listed_pull_request_applied?).to be(false)
    end

    it 'is false when the merge request has no mapping' do
      merge_request

      expect(listed_pull_request_applied?).to be(false)
    end

    it 'is false when the mapping has no version yet' do
      map_record(merge_request, kind: :pull_request, provider_object_xid: 202).update!(provider_updated_at: nil)

      expect(listed_pull_request_applied?).to be(false)
    end

    it 'is false when the mapping is older than the listed version' do
      map_record(merge_request, kind: :pull_request, provider_object_xid: 202,
        provider_updated_at: provider_updated_at - 1.minute)

      expect(listed_pull_request_applied?).to be(false)
    end

    it 'is true when the mapping is at or past the listed version' do
      mapping = map_record(merge_request, kind: :pull_request, provider_object_xid: 202,
        provider_updated_at: provider_updated_at)

      expect(listed_pull_request_applied?).to be(true)

      mapping.update!(provider_updated_at: provider_updated_at + 1.minute)

      expect(service.listed_pull_request_applied?(provider_issue)).to be(true)
    end
  end

  describe '#listed_version_applied?' do
    let(:issue) { create(:issue, project: project, iid: 4, imported_from: :github) }
    let(:merge_request) { create(:merge_request, source_project: project, iid: 5, imported_from: :github) }
    let(:listed_issue) { { id: 101, number: 4, updated_at: provider_updated_at } }
    let(:listed_pull_request) do
      { id: 102, number: 5, updated_at: provider_updated_at, pull_request: { url: 'redacted' } }
    end

    it 'is false without a mapping' do
      expect(service.listed_version_applied?(listed_issue)).to be(false)
      expect(service.listed_version_applied?(listed_pull_request)).to be(false)
    end

    it 'is false when the mapping is older than the listed version' do
      map_record(issue, kind: :issue, provider_object_xid: 101, provider_updated_at: provider_updated_at - 1.minute)
      map_record(merge_request, kind: :pull_request, provider_object_xid: 202,
        provider_updated_at: provider_updated_at - 1.minute)

      expect(service.listed_version_applied?(listed_issue)).to be(false)
      expect(service.listed_version_applied?(listed_pull_request)).to be(false)
    end

    it 'is true when the mapping is at the listed version' do
      map_record(issue, kind: :issue, provider_object_xid: 101, provider_updated_at: provider_updated_at)
      map_record(merge_request, kind: :pull_request, provider_object_xid: 202, provider_updated_at: provider_updated_at)

      expect(service.listed_version_applied?(listed_issue)).to be(true)
      expect(service.listed_version_applied?(listed_pull_request)).to be(true)
    end
  end

  it 'rejects a mapped issue that was created in GitLab' do
    issue = create(:issue, project: project, iid: 42, imported_from: :none)
    map_record(issue, kind: :issue, provider_object_xid: 7001)

    expect do
      service.execute(kind: :issue, provider_object: { id: 7001 }, representation: representation)
    end.to raise_error(Import::Sync::Errors::MappingConflictError, /overwrite/)

    expect(fence).not_to have_received(:verify!)
  end

  it 'rejects a mapped record with a different IID' do
    issue = create(:issue, project: project, iid: 43, imported_from: :github)
    map_record(issue, kind: :issue, provider_object_xid: 7001)

    expect do
      service.execute(kind: :issue, provider_object: { id: 7001 }, representation: representation)
    end.to raise_error(Import::Sync::Errors::MappingConflictError, /IID/)
  end

  it 'rejects a mapping whose record has the wrong type' do
    note = create(:note, project: project, imported_from: :github)
    map_record(note, kind: :issue, provider_object_xid: 7001, column: :note)

    expect do
      service.execute(kind: :issue, provider_object: { id: 7001 }, representation: representation)
    end.to raise_error(Import::Sync::Errors::MappingConflictError, /wrong GitLab record type/)

    expect(importer).not_to have_received(:push_placeholder_references)
    expect(fence).not_to have_received(:verify!)
  end

  it 'rejects a mapped record from another project' do
    issue = create(:issue, iid: 42, imported_from: :github)
    map_record(issue, kind: :issue, provider_object_xid: 7001)

    expect do
      service.execute(kind: :issue, provider_object: { id: 7001 }, representation: representation)
    end.to raise_error(Import::Sync::Errors::MappingConflictError, /synced project/)
  end

  context 'when there is no mapping' do
    it 'skips and logs an existing same-IID issue without creating or mapping it' do
      issue = create(:issue, project: project, iid: 42, title: 'Original', imported_from: :github)

      expect(logger).to receive(:warn).with(
        message: 'skipping unmapped GitHub object',
        import_sync_repository_id: repository.id,
        Labkit::Fields::GL_PROJECT_ID => project.id,
        kind: :issue,
        iid: 42
      )

      expect do
        result = service.execute(kind: :issue, provider_object: { id: 7001 }, representation: representation)

        expect(result).to be_nil
      end.not_to change { Import::Sync::ExternalObject.count }

      expect(importer).not_to have_received(:import_attributes)
      expect(issue.reload.title).to eq('Original')
      expect(fence).not_to have_received(:verify!)
    end

    it 'skips an existing same-IID issue that was created in GitLab' do
      issue = create(:issue, project: project, iid: 42, title: 'Local', imported_from: :none)

      expect(logger).to receive(:warn).with(hash_including(kind: :issue, iid: 42))

      expect(service.execute(kind: :issue, provider_object: { id: 7001 }, representation: representation)).to be_nil
      expect(issue.reload.title).to eq('Local')
    end

    it 'creates a new-IID issue through the importer and maps it' do
      imported_issue = nil
      allow(importer).to receive(:import_attributes).and_return(
        import_attributes.merge(state_id: Issue.available_states.fetch(:opened))
      )
      allow(importer).to receive(:execute) do
        imported_issue = create(:issue, project: project, iid: 42, imported_from: :github)
      end
      issue_counter_cache_keys.each { |key| Rails.cache.write(key, 17) }

      expect do
        service.execute(kind: :issue, provider_object: { id: 7001 }, representation: representation)
      end.to change { Import::Sync::ExternalObject.count }.by(1)

      expect(importer).to have_received(:execute)
      expect(mapping_for(:issue, 7001).local_record).to eq(imported_issue)
      expect(issue_counter_cache_keys.map { |key| Rails.cache.read(key) }).to all(be_nil)
    end

    it 'claims a created issue before the fence check so a retry updates it instead of skipping it' do
      imported_issue = nil
      allow(importer).to receive(:execute) do
        imported_issue = create(:issue, project: project, iid: 42, title: 'Created', imported_from: :github)
      end
      lose_lease_on_fence_check(2)

      expect { service.execute(kind: :issue, provider_object: { id: 7001 }, representation: representation) }
        .to raise_error(Import::Sync::Repositories::ApplicationLease::LostLeaseError, 'lost')

      expect(mapping_for(:issue, 7001)).to have_attributes(local_record: imported_issue, provider_updated_at: nil)

      expect(logger).not_to receive(:warn)
      expect do
        service.execute(kind: :issue, provider_object: { id: 7001 }, representation: representation)
      end.not_to change { project.issues.count }

      expect(importer).to have_received(:execute).once
      expect(imported_issue.reload.title).to eq('Current GitHub title')
      expect(mapping_for(:issue, 7001).provider_updated_at).to be_like_time(provider_updated_at)
    end

    it 'claims an issue the importer committed before raising' do
      imported_issue = nil
      allow(importer).to receive(:import_attributes).and_return(
        import_attributes.merge(state_id: Issue.available_states.fetch(:opened))
      )
      allow(importer).to receive(:execute) do
        imported_issue = create(:issue, project: project, iid: 42, imported_from: :github)
        raise StandardError, 'placeholder push failed'
      end
      issue_counter_cache_keys.each { |key| Rails.cache.write(key, 17) }

      expect { service.execute(kind: :issue, provider_object: { id: 7001 }, representation: representation) }
        .to raise_error(StandardError, 'placeholder push failed')

      expect(mapping_for(:issue, 7001)).to have_attributes(local_record: imported_issue, provider_updated_at: nil)
      expect(issue_counter_cache_keys.map { |key| Rails.cache.read(key) }).to all(be_nil)
    end

    it 'claims nothing when the importer fails before creating the issue' do
      allow(importer).to receive(:execute).and_raise(StandardError, 'rate limited')

      expect { service.execute(kind: :issue, provider_object: { id: 7001 }, representation: representation) }
        .to raise_error(StandardError, 'rate limited')

      expect(mapping_for(:issue, 7001)).to be_nil
    end

    it 'does not claim a same-IID issue created in GitLab while the importer failed' do
      allow(importer).to receive(:execute) do
        create(:issue, project: project, iid: 42, imported_from: :none)
        raise StandardError, 'duplicate iid'
      end

      expect { service.execute(kind: :issue, provider_object: { id: 7001 }, representation: representation) }
        .to raise_error(StandardError, 'duplicate iid')

      expect(mapping_for(:issue, 7001)).to be_nil
    end

    it 'preserves a partial-create importer error when cache eviction also fails' do
      importer_error = StandardError.new('placeholder push failed')
      cache_error = StandardError.new('cache unavailable')
      allow(importer).to receive(:import_attributes).and_return(
        import_attributes.merge(state_id: Issue.available_states.fetch(:opened))
      )
      allow(importer).to receive(:execute) do
        create(:issue, project: project, iid: 42, imported_from: :github)
        raise importer_error
      end
      allow(Projects::OpenIssuesCountService).to receive(:new).with(project).and_raise(cache_error)
      expect(Gitlab::ErrorTracking).to receive(:track_exception).with(
        cache_error,
        project_id: project.id,
        provider_kind: :issue,
        provider_object_xid: 7001
      )

      expect do
        service.execute(kind: :issue, provider_object: { id: 7001 }, representation: representation)
      end.to raise_error { |error| expect(error).to equal(importer_error) }
    end
  end

  context 'for a pull request' do
    let(:pull_request_representation) do
      instance_double(
        Gitlab::GithubImport::Representation::PullRequest,
        iid: 7,
        assignee: nil,
        milestone_number: nil,
        source_branch_sha: 'c' * 40,
        target_branch: 'master',
        updated_at: provider_updated_at
      )
    end

    let(:pull_request_attributes) do
      {
        iid: 7,
        title: 'Current GitHub pull request',
        state_id: MergeRequest.available_states[:closed],
        updated_at: provider_updated_at,
        imported_from: Import::HasImportSource::IMPORT_SOURCES[:github]
      }
    end

    let(:pull_request_importer) do
      instance_double(
        Gitlab::GithubImport::Importer::PullRequestImporter,
        import_attributes: pull_request_attributes,
        pull_request: pull_request_representation,
        set_merge_request_assignees: nil,
        insert_git_data: nil,
        push_placeholder_references: nil
      )
    end

    let(:merge_request) do
      create(
        :merge_request,
        source_project: project,
        target_project: project,
        iid: 7,
        title: 'Initial pull request',
        state: :opened,
        imported_from: :github
      )
    end

    before do
      allow(Gitlab::GithubImport::Importer::PullRequestImporter).to receive(:new).and_return(pull_request_importer)
    end

    def execute_pull_request(&block)
      service.execute(
        kind: :pull_request,
        provider_object: { id: 8001 },
        representation: pull_request_representation,
        &block
      )
    end

    context 'when reusing attachment uploads' do
      let(:record) { merge_request }
      let(:text_column) { :description }

      before do
        map_record(record, kind: :pull_request, provider_object_xid: 8001)
      end

      def sync(text)
        allow(pull_request_importer).to receive(:import_attributes)
          .and_return(pull_request_attributes.merge(description: text))
        execute_pull_request
      end

      it_behaves_like 'a sync pass that reuses attachment uploads'
    end

    it 'updates and closes a mapped merge request' do
      map_record(merge_request, kind: :pull_request, provider_object_xid: 8001)
      Rails.cache.write(merge_request_counter_cache_key, 17)

      execute_pull_request

      expect(merge_request.reload).to have_attributes(title: 'Current GitHub pull request', state: 'closed')
      expect(pull_request_importer).to have_received(:set_merge_request_assignees).with(merge_request)
      expect(pull_request_importer).to have_received(:insert_git_data).with(merge_request, false)
      expect(pull_request_importer).not_to have_received(:push_placeholder_references)
      expect(mapping_for(:pull_request, 8001).local_record).to eq(merge_request)
      expect(Rails.cache.read(merge_request_counter_cache_key)).to be_nil
    end

    it 'writes the version only after the given block succeeds' do
      map_record(merge_request, kind: :pull_request, provider_object_xid: 8001)

      expect { execute_pull_request { raise 'reviews failed' } }.to raise_error(RuntimeError, 'reviews failed')
      expect(mapping_for(:pull_request, 8001).provider_updated_at).not_to be_like_time(provider_updated_at)

      expect { |block| execute_pull_request(&block) }.to yield_control.once
      expect(mapping_for(:pull_request, 8001).provider_updated_at).to be_like_time(provider_updated_at)
    end

    it 'passes the updated merge request to the given block' do
      map_record(merge_request, kind: :pull_request, provider_object_xid: 8001)

      expect { |block| execute_pull_request(&block) }.to yield_with_args(merge_request)
    end

    it 'passes the merge request it created to the given block' do
      allow(pull_request_importer).to receive(:import_attributes).and_return(
        pull_request_attributes.merge(state_id: MergeRequest.available_states.fetch(:opened))
      )
      allow(pull_request_importer).to receive(:execute) do
        create(:merge_request, source_project: project, target_project: project, iid: 7, imported_from: :github)
      end

      expect { |block| execute_pull_request(&block) }
        .to yield_with_args(an_object_having_attributes(class: MergeRequest, iid: 7))
    end

    it 'does not call the given block when the version is already applied' do
      map_record(
        merge_request, kind: :pull_request, provider_object_xid: 8001, provider_updated_at: provider_updated_at
      )

      expect { |block| execute_pull_request(&block) }.not_to yield_control
    end

    it 'preserves the merge request counter cache across non-open states' do
      merge_request.update!(state: :closed)
      map_record(merge_request, kind: :pull_request, provider_object_xid: 8001)
      allow(pull_request_importer).to receive(:import_attributes).and_return(
        pull_request_attributes.merge(state_id: MergeRequest.available_states.fetch(:merged))
      )
      Rails.cache.write(merge_request_counter_cache_key, 17)

      execute_pull_request

      expect(merge_request.reload).to have_attributes(title: 'Current GitHub pull request', state: 'merged')
      expect(Rails.cache.read(merge_request_counter_cache_key)).to eq(17)
    end

    it 'applies the GitHub labels to the merge request', :clean_gitlab_redis_shared_state do
      label = create(:label, project: project, title: 'bug')
      removed_label = create(:label, project: project, title: 'wontfix')
      merge_request.update!(labels: [removed_label])
      map_record(merge_request, kind: :pull_request, provider_object_xid: 8001)

      service.execute(
        kind: :pull_request,
        provider_object: { id: 8001, labels: [{ name: 'bug', color: 'fc2929' }] },
        representation: pull_request_representation
      )

      expect(merge_request.reload.labels).to contain_exactly(label)
    end

    it 'applies the GitHub labels to a merge request it creates', :clean_gitlab_redis_shared_state do
      allow(pull_request_importer).to receive(:execute) do
        create(:merge_request, source_project: project, target_project: project, iid: 7, imported_from: :github)
      end

      service.execute(
        kind: :pull_request,
        provider_object: { id: 8001, labels: [{ name: 'new feature', color: 'fc2929' }] },
        representation: pull_request_representation
      )

      expect(project.merge_requests.find_by_iid(7).labels).to contain_exactly(have_attributes(title: 'new feature'))
    end

    # A comment or label edit bumps the pull request's updated_at, and a rebuild adds a diff version.
    it 'leaves the Git data alone when the head and target branch are unchanged' do
      map_record(merge_request, kind: :pull_request, provider_object_xid: 8001)
      allow(pull_request_representation).to receive_messages(
        source_branch_sha: merge_request.merge_request_diff.head_commit_sha,
        target_branch: merge_request.target_branch
      )

      execute_pull_request

      expect(merge_request.reload.title).to eq('Current GitHub pull request')
      expect(pull_request_importer).not_to have_received(:insert_git_data)
      expect(mapping_for(:pull_request, 8001).provider_updated_at).to be_like_time(provider_updated_at)
    end

    it 'applies the Git data again when only the target branch changed' do
      map_record(merge_request, kind: :pull_request, provider_object_xid: 8001)
      allow(pull_request_representation).to receive_messages(
        source_branch_sha: merge_request.merge_request_diff.head_commit_sha,
        target_branch: 'release'
      )

      execute_pull_request

      expect(pull_request_importer).to have_received(:insert_git_data).with(merge_request, false)
    end

    it 'creates a new pull request using the merge request the importer returned' do
      imported_merge_request = nil
      allow(pull_request_importer).to receive(:import_attributes).and_return(
        pull_request_attributes.merge(state_id: MergeRequest.available_states.fetch(:opened))
      )
      allow(pull_request_importer).to receive(:execute) do
        imported_merge_request = create(
          :merge_request,
          source_project: project,
          target_project: project,
          iid: 7,
          state: :opened,
          imported_from: :github
        )
      end
      Rails.cache.write(merge_request_counter_cache_key, 17)

      execute_pull_request

      expect(mapping_for(:pull_request, 8001).local_record).to eq(imported_merge_request)
      expect(Rails.cache.read(merge_request_counter_cache_key)).to be_nil
    end

    it 'raises instead of mapping when the importer returns no merge request' do
      allow(pull_request_importer).to receive(:execute).and_return(nil)

      expect { execute_pull_request }
        .to raise_error(Import::Sync::Errors::ProviderObjectError, /could not be created/)

      expect(mapping_for(:pull_request, 8001)).to be_nil
    end

    it 'claims a merge request the importer committed before its Git data write failed' do
      created_merge_request = nil
      allow(pull_request_importer).to receive(:execute) do
        created_merge_request = create(
          :merge_request, source_project: project, target_project: project, iid: 7, imported_from: :github
        )
        raise Gitlab::Git::CommandError, 'Git data write failed'
      end

      expect { execute_pull_request }.to raise_error(Gitlab::Git::CommandError, 'Git data write failed')

      expect(mapping_for(:pull_request, 8001))
        .to have_attributes(local_record: created_merge_request, provider_updated_at: nil)

      execute_pull_request

      expect(pull_request_importer).to have_received(:execute).once
      expect(pull_request_importer).to have_received(:insert_git_data).with(created_merge_request, false)
      expect(created_merge_request.reload).to have_attributes(title: 'Current GitHub pull request', state: 'closed')
      expect(mapping_for(:pull_request, 8001).provider_updated_at).to be_like_time(provider_updated_at)
    end

    it 'skips an existing same-IID merge request without reaching the importer adoption path' do
      merge_request
      allow(pull_request_importer).to receive(:execute)

      expect(logger).to receive(:warn).with(
        message: 'skipping unmapped GitHub object',
        import_sync_repository_id: repository.id,
        Labkit::Fields::GL_PROJECT_ID => project.id,
        kind: :pull_request,
        iid: 7
      )

      expect { expect(execute_pull_request).to be_nil }.not_to change { Import::Sync::ExternalObject.count }

      expect(pull_request_importer).not_to have_received(:execute)
      expect(pull_request_importer).not_to have_received(:insert_git_data)
      expect(merge_request.reload.title).to eq('Initial pull request')
      expect(fence).not_to have_received(:verify!)
    end

    it 'retries pull request Git data before its mapping is version-current' do
      map_record(merge_request, kind: :pull_request, provider_object_xid: 8001)
      git_data_attempts = 0
      allow(pull_request_importer).to receive(:insert_git_data) do
        git_data_attempts += 1
        raise Gitlab::Git::CommandError, 'Git data write failed' if git_data_attempts == 1
      end
      Rails.cache.write(merge_request_counter_cache_key, 17)

      expect { execute_pull_request }.to raise_error(Gitlab::Git::CommandError, 'Git data write failed')

      expect(merge_request.reload).to have_attributes(title: 'Current GitHub pull request', state: 'closed')
      expect(mapping_for(:pull_request, 8001).provider_updated_at).not_to be_like_time(provider_updated_at)

      execute_pull_request

      expect(git_data_attempts).to eq(2)
      expect(mapping_for(:pull_request, 8001)).to have_attributes(
        local_record: merge_request,
        provider_updated_at: provider_updated_at
      )
    end

    it 'reapplies pull request Git data when its mapping version is stale' do
      merge_request.update!(title: 'Current GitHub pull request', state: :closed, updated_at: provider_updated_at)
      mapping = map_record(
        merge_request,
        kind: :pull_request,
        provider_object_xid: 8001,
        provider_updated_at: provider_updated_at - 1.minute
      )

      execute_pull_request

      expect(pull_request_importer).to have_received(:insert_git_data).with(merge_request, false)
      expect(mapping.reload.provider_updated_at).to be_like_time(provider_updated_at)
    end

    context 'with a real repository and diff versions' do
      let(:repository) { create(:import_sync_repository, :oauth, project: create(:project, :repository)) }
      let!(:original_diff) { merge_request.merge_request_diff }
      let(:original_head_sha) { original_diff.head_commit_sha }
      let(:moved_head_sha) { project.repository.commit('improve/awesome').sha }
      let(:pull_request_head_sha) { original_head_sha }
      let(:pull_request_target_branch) { merge_request.target_branch }

      before do
        map_record(merge_request, kind: :pull_request, provider_object_xid: 8001)
        allow(pull_request_representation).to receive_messages(
          source_branch_sha: pull_request_head_sha,
          target_branch: pull_request_target_branch,
          target_branch_sha: project.repository.commit(pull_request_target_branch).sha
        )
        # The parent context stubs .new with the double; the real importer has to build the diff here.
        allow(Gitlab::GithubImport::Importer::PullRequestImporter).to receive(:new).and_call_original
        allow_next_instance_of(Gitlab::GithubImport::Importer::PullRequestImporter) do |importer|
          allow(importer).to receive_messages(
            import_attributes: pull_request_attributes.merge(target_branch: pull_request_target_branch),
            set_merge_request_assignees: nil
          )
        end
      end

      def diff_ids
        merge_request.merge_request_diffs.reload.ids
      end

      context 'when the head moved' do
        let(:pull_request_head_sha) { moved_head_sha }

        it 'adds a diff version and keeps the existing one', :aggregate_failures do
          expect { execute_pull_request }.to change { merge_request.merge_request_diffs.count }.from(1).to(2)

          new_diff = merge_request.merge_request_diffs.where.not(id: original_diff.id).sole
          expect(diff_ids).to match_array([original_diff.id, new_diff.id])
          expect(new_diff.head_commit_sha).to eq(moved_head_sha)
          expect(merge_request.reload.latest_merge_request_diff_id).to eq(new_diff.id)
        end

        shared_examples 'a pull request update that adds no diff version' do
          it 'creates and deletes no diff, leaves the latest one as is and still records the mapping',
            :aggregate_failures do
            expect(logger).to receive(:info).with(
              message: 'skipping new merge request diff version, diff limit reached',
              import_sync_repository_id: repository.id,
              Labkit::Fields::GL_PROJECT_ID => project.id,
              merge_request_id: merge_request.id
            )

            execute_pull_request

            expect(diff_ids).to eq([original_diff.id])
            expect(merge_request.reload.latest_merge_request_diff_id).to eq(original_diff.id)
            expect(mapping_for(:pull_request, 8001).provider_updated_at).to be_like_time(provider_updated_at)
          end
        end

        context 'when the diff versions limit is reached' do
          before do
            stub_application_setting(diff_max_versions: 1)
          end

          it_behaves_like 'a pull request update that adds no diff version'
        end

        context 'when the diff commits limit is reached' do
          before do
            stub_application_setting(diff_max_commits: 1)
          end

          it_behaves_like 'a pull request update that adds no diff version'
        end
      end

      context 'when the target branch changed' do
        let(:pull_request_target_branch) { 'improve/awesome' }

        it 'adds a diff version and keeps the existing one', :aggregate_failures do
          expect { execute_pull_request }.to change { merge_request.merge_request_diffs.count }.from(1).to(2)

          new_diff = merge_request.merge_request_diffs.where.not(id: original_diff.id).sole
          expect(diff_ids).to match_array([original_diff.id, new_diff.id])
          expect(new_diff).to have_attributes(
            head_commit_sha: original_head_sha,
            start_commit_sha: project.repository.commit('improve/awesome').sha
          )
          expect(merge_request.reload).to have_attributes(
            target_branch: 'improve/awesome',
            latest_merge_request_diff_id: new_diff.id
          )
        end
      end
    end
  end

  context 'for an issue comment' do
    let(:issue) { create(:issue, project: project, iid: 42, imported_from: :github) }
    let(:comment_created_at) { Time.zone.parse('2026-08-24 09:00:00') }
    let(:comment_representation) do
      instance_double(
        Gitlab::GithubImport::Representation::Note,
        updated_at: provider_updated_at,
        noteable_id: 42,
        noteable_type: 'Issue'
      )
    end

    let(:comment_attributes) do
      {
        noteable_type: 'Issue',
        noteable_id: issue.id,
        project_id: project.id,
        author_id: project.creator_id,
        note: 'Edited on GitHub',
        discussion_id: 'a' * 40,
        system: false,
        created_at: comment_created_at,
        updated_at: provider_updated_at,
        imported_from: Import::HasImportSource::IMPORT_SOURCES[:github]
      }
    end

    let(:note_importer) do
      instance_double(
        Gitlab::GithubImport::Importer::NoteImporter,
        import_attributes: comment_attributes,
        find_noteable_id: issue.id,
        push_placeholder_references: nil
      )
    end

    before do
      allow(Gitlab::GithubImport::Importer::NoteImporter).to receive(:new).and_return(note_importer)
    end

    def execute_comment
      service.execute(
        kind: :issue_comment,
        provider_object: { id: 9001 },
        representation: comment_representation
      )
    end

    context 'when reusing attachment uploads' do
      let(:record) do
        create(:note, project: project, noteable: issue, author: project.creator,
          discussion_id: comment_attributes[:discussion_id], created_at: comment_created_at, imported_from: :github)
      end

      let(:text_column) { :note }

      before do
        map_record(record, kind: :issue_comment, provider_object_xid: 9001)
      end

      def sync(text)
        allow(note_importer).to receive(:import_attributes).and_return(comment_attributes.merge(note: text))
        execute_comment
      end

      it_behaves_like 'a sync pass that reuses attachment uploads'
    end

    it 'updates a mapped note without duplicating it' do
      note = create(
        :note,
        project: project,
        noteable: issue,
        author: project.creator,
        note: 'Initial body',
        discussion_id: comment_attributes[:discussion_id],
        created_at: comment_created_at,
        imported_from: :github
      )
      map_record(note, kind: :issue_comment, provider_object_xid: 9001)

      expect(note_importer).not_to receive(:execute)

      expect { execute_comment }.not_to change { project.notes.count }

      expect(note.reload.note).to eq('Edited on GitHub')
      expect(note_importer).not_to have_received(:push_placeholder_references)
      expect(mapping_for(:issue_comment, 9001).local_record).to eq(note)
    end

    it 'keeps the discussion id assigned at creation and leaves an unchanged note untouched' do
      note = create(
        :note,
        project: project,
        noteable: issue,
        author: project.creator,
        note: 'Edited on GitHub',
        discussion_id: 'b' * 40,
        created_at: comment_created_at,
        updated_at: provider_updated_at,
        imported_from: :github
      )
      map_record(note, kind: :issue_comment, provider_object_xid: 9001)

      expect { execute_comment }.not_to change { note.reload.attributes }

      expect(note.discussion_id).to eq('b' * 40)
      expect(note_importer).not_to have_received(:push_placeholder_references)
    end

    it 'does not overwrite the discussion id when the note body changes' do
      note = create(
        :note,
        project: project,
        noteable: issue,
        author: project.creator,
        note: 'Initial body',
        discussion_id: 'b' * 40,
        created_at: comment_created_at,
        imported_from: :github
      )
      map_record(note, kind: :issue_comment, provider_object_xid: 9001)

      execute_comment

      expect(note.reload).to have_attributes(note: 'Edited on GitHub', discussion_id: 'b' * 40)
    end

    it 'creates and maps a comment under a mapped parent using the imported note id' do
      map_record(issue, kind: :issue, provider_object_xid: 7001)
      imported_note = build(:note, project: project, noteable: issue, author: project.creator, imported_from: :github)
      allow(note_importer).to receive(:execute) { imported_note.save! }
      allow(note_importer).to receive(:imported_note_id) { imported_note.id }

      expect { execute_comment }.to change { project.notes.count }.by(1)

      expect(mapping_for(:issue_comment, 9001).local_record).to eq(imported_note)
    end

    it 'claims a created note before the fence check so a retry does not insert a duplicate' do
      map_record(issue, kind: :issue, provider_object_xid: 7001)
      imported_note = build(:note, project: project, noteable: issue, author: project.creator, imported_from: :github)
      allow(note_importer).to receive(:execute) { imported_note.save! }
      allow(note_importer).to receive(:imported_note_id) { imported_note.id }
      lose_lease_on_fence_check(2)

      expect { execute_comment }.to raise_error(Import::Sync::Repositories::ApplicationLease::LostLeaseError, 'lost')

      expect(mapping_for(:issue_comment, 9001))
        .to have_attributes(local_record: imported_note, provider_updated_at: nil)

      expect { execute_comment }.not_to change { project.notes.count }

      expect(note_importer).to have_received(:execute).once
      expect(imported_note.reload.note).to eq('Edited on GitHub')
      expect(mapping_for(:issue_comment, 9001).provider_updated_at).to be_like_time(provider_updated_at)
    end

    it 'creates and maps a comment under a mapped merge request' do
      merge_request = create(:merge_request, source_project: project, target_project: project, imported_from: :github)
      map_record(merge_request, kind: :pull_request, provider_object_xid: 8001)
      allow(comment_representation).to receive_messages(noteable_type: 'MergeRequest', noteable_id: merge_request.iid)
      imported_note = build(:note, project: project, noteable: merge_request, author: project.creator,
        imported_from: :github)
      allow(note_importer).to receive_messages(
        find_noteable_id: merge_request.id,
        import_attributes: comment_attributes.merge(noteable_type: 'MergeRequest', noteable_id: merge_request.id)
      )
      allow(note_importer).to receive(:execute) { imported_note.save! }
      allow(note_importer).to receive(:imported_note_id) { imported_note.id }

      expect { execute_comment }.to change { project.notes.count }.by(1)

      expect(mapping_for(:issue_comment, 9001).local_record).to eq(imported_note)
    end

    it 'claims a note the importer inserted before raising' do
      map_record(issue, kind: :issue, provider_object_xid: 7001)
      imported_note = build(:note, project: project, noteable: issue, author: project.creator, imported_from: :github)
      allow(note_importer).to receive(:execute) do
        imported_note.save!
        raise StandardError, 'placeholder push failed'
      end
      allow(note_importer).to receive(:imported_note_id) { imported_note.id }

      expect { execute_comment }.to raise_error(StandardError, 'placeholder push failed')

      expect(mapping_for(:issue_comment, 9001))
        .to have_attributes(local_record: imported_note, provider_updated_at: nil)
    end

    it 'claims nothing when the importer fails before inserting the note' do
      map_record(issue, kind: :issue, provider_object_xid: 7001)
      allow(note_importer).to receive(:imported_note_id).and_return(nil)
      allow(note_importer).to receive(:execute).and_raise(StandardError, 'rate limited')

      expect { execute_comment }.to raise_error(StandardError, 'rate limited')

      expect(mapping_for(:issue_comment, 9001)).to be_nil
    end

    it 'skips and logs a comment whose parent belongs to another project' do
      other_issue = create(:issue, iid: 42, imported_from: :github)
      allow(note_importer).to receive(:find_noteable_id).and_return(other_issue.id)

      expect(note_importer).not_to receive(:execute)
      expect(logger).to receive(:warn).with(hash_including(kind: :issue_comment, iid: 42))

      expect(execute_comment).to be_nil
    end

    it 'skips and logs a comment whose parent is not mapped' do
      expect(note_importer).not_to receive(:execute)
      expect(logger).to receive(:warn).with(
        message: 'skipping unmapped GitHub object',
        import_sync_repository_id: repository.id,
        Labkit::Fields::GL_PROJECT_ID => project.id,
        kind: :issue_comment,
        iid: 42
      )

      expect { expect(execute_comment).to be_nil }
        .to not_change { Import::Sync::ExternalObject.count }
        .and not_change { project.notes.count }

      expect(note_importer).not_to have_received(:import_attributes)
    end

    it 'skips and logs a comment whose parent does not exist' do
      allow(note_importer).to receive(:find_noteable_id).and_return(nil)

      expect(note_importer).not_to receive(:execute)
      expect(logger).to receive(:warn).with(hash_including(kind: :issue_comment))

      expect(execute_comment).to be_nil
    end
  end

  context 'for a review comment' do
    let(:merge_request) do
      create(:merge_request, source_project: project, target_project: project, iid: 7, imported_from: :github)
    end

    let(:review_comment_representation) do
      instance_double(
        Gitlab::GithubImport::Representation::DiffNote,
        updated_at: provider_updated_at,
        noteable_id: 7,
        noteable_type: 'MergeRequest'
      )
    end

    let(:review_comment_attributes) do
      {
        noteable_type: 'MergeRequest',
        noteable_id: merge_request.id,
        project_id: project.id,
        author_id: project.creator_id,
        note: 'Edited on GitHub',
        discussion_id: 'c' * 40,
        system: false,
        updated_at: provider_updated_at,
        imported_from: Import::HasImportSource::IMPORT_SOURCES[:github]
      }
    end

    let(:diff_note_importer) do
      instance_double(
        Gitlab::GithubImport::Importer::DiffNoteImporter,
        import_attributes: review_comment_attributes,
        find_noteable_id: merge_request.id
      )
    end

    let(:diff_note) do
      create(
        :legacy_diff_note_on_merge_request,
        project: project,
        noteable: merge_request,
        author: project.creator,
        note: 'Initial body',
        discussion_id: 'd' * 40,
        imported_from: :github
      )
    end

    before do
      allow(Gitlab::GithubImport::Importer::DiffNoteImporter).to receive(:new).and_return(diff_note_importer)
    end

    def execute_review_comment
      service.execute(
        kind: :review_comment,
        provider_object: { id: 9101 },
        representation: review_comment_representation
      )
    end

    it 'updates a mapped diff note and keeps its type and discussion' do
      map_record(diff_note, kind: :review_comment, provider_object_xid: 9101)

      expect(diff_note_importer).not_to receive(:execute)

      expect { execute_review_comment }.not_to change { project.notes.count }

      expect(diff_note.reload).to have_attributes(
        class: LegacyDiffNote, note: 'Edited on GitHub', discussion_id: 'd' * 40
      )
      expect(mapping_for(:review_comment, 9101)).to have_attributes(
        local_record: diff_note, provider_updated_at: provider_updated_at
      )
    end

    it 'creates and maps a diff note under a mapped merge request' do
      map_record(merge_request, kind: :pull_request, provider_object_xid: 8001)
      allow(diff_note_importer).to receive(:execute) { diff_note }
      allow(diff_note_importer).to receive(:imported_note_id) { diff_note.id }

      execute_review_comment

      expect(mapping_for(:review_comment, 9101).local_record).to eq(diff_note)
    end

    it 'skips and logs a diff note whose merge request is not mapped' do
      expect(diff_note_importer).not_to receive(:execute)
      expect(logger).to receive(:warn).with(hash_including(kind: :review_comment, iid: 7))

      expect { expect(execute_review_comment).to be_nil }
        .not_to change { Import::Sync::ExternalObject.count }
    end

    it 'rewrites attachment links of a diff note' do
      project.build_or_assign_import_data(data: { 'optional_stages' => { 'attachments_import' => true } }).save!
      attachments_importer = instance_double(Gitlab::GithubImport::Importer::NoteAttachmentsImporter, execute: nil)
      allow(Gitlab::GithubImport::Importer::NoteAttachmentsImporter).to receive(:new).and_return(attachments_importer)
      map_record(diff_note, kind: :review_comment, provider_object_xid: 9101)

      execute_review_comment

      expect(Gitlab::GithubImport::Importer::NoteAttachmentsImporter).to have_received(:new).with(
        an_object_having_attributes(record_type: 'Note', record_db_id: diff_note.id), project, client,
        reuse_upload: nil, record_upload: an_instance_of(Proc)
      )
    end
  end

  describe '#execute_review' do
    let(:merge_request) do
      create(:merge_request, source_project: project, target_project: project, iid: 7, imported_from: :github)
    end

    let(:submitted_at) { Time.zone.parse('2026-08-25 11:30:00') }
    let(:updated_at) { submitted_at + 2.days }
    let(:version_timestamp) { submitted_at }
    let(:dismissed) { false }
    let(:author) { Gitlab::GithubImport::Representation::User.new(id: 4, login: 'alice') }
    let(:review_representation) do
      instance_double(
        Gitlab::GithubImport::Representation::PullRequestReview,
        submitted_at: submitted_at, version_timestamp: version_timestamp, dismissed?: dismissed,
        author: author, merge_request_iid: 7
      )
    end

    let(:review_note) do
      create(:note, project: project, noteable: merge_request, author: project.creator, imported_from: :github)
    end

    let(:review_importer) do
      instance_double(
        Gitlab::GithubImport::Importer::PullRequests::ReviewImporter,
        execute: nil, imported_note: nil, update_review_note!: nil
      )
    end

    let(:approval_remover) do
      instance_double(Import::Sync::Repositories::WorkItems::RemoveReviewApprovalService, execute: nil)
    end

    let(:user_finder) { instance_double(Gitlab::GithubImport::UserFinder) }

    before do
      allow(Gitlab::GithubImport::Importer::PullRequests::ReviewImporter).to receive(:new)
        .with(review_representation, project, client)
        .and_return(review_importer)
      allow(Import::Sync::Repositories::WorkItems::RemoveReviewApprovalService).to receive(:new)
        .with(repository, client: client)
        .and_return(approval_remover)
      allow(Gitlab::GithubImport::UserFinder).to receive(:new).with(project, client).and_return(user_finder)
      # GitHub user 4 is GitLab user 1, GitHub user 5 is GitLab user 2.
      allow(user_finder).to receive(:user_id_for) { |user| user[:id] == 4 ? 1 : 2 }
    end

    def execute_review(**options)
      service.execute_review(provider_object: { id: 9201 }, representation: review_representation, **options)
    end

    it 'applies the review without adding a reviewer and maps its note' do
      allow(review_importer).to receive(:imported_note).and_return(review_note)

      execute_review

      expect(review_importer).to have_received(:execute).with(add_reviewer: false, add_review_note: true)
      expect(mapping_for(:review, 9201))
        .to have_attributes(local_record: review_note, provider_updated_at: submitted_at)
      expect(fence).to have_received(:verify!).once
    end

    it 'leaves a mapped review alone' do
      map_record(review_note, kind: :review, provider_object_xid: 9201, provider_updated_at: submitted_at)

      execute_review

      expect(review_importer).not_to have_received(:execute)
      expect(fence).not_to have_received(:verify!)
    end

    it 'maps nothing when the review added no note' do
      expect { execute_review }.not_to change { Import::Sync::ExternalObject.count }

      expect(review_importer).to have_received(:execute)
    end

    it 'claims the review note when the importer fails after saving it' do
      allow(review_importer).to receive(:imported_note).and_return(review_note)
      allow(review_importer).to receive(:execute).and_raise(StandardError, 'approval failed')

      expect { execute_review }.to raise_error(StandardError, 'approval failed')

      expect(mapping_for(:review, 9201)).to have_attributes(local_record: review_note, provider_updated_at: nil)
    end

    it 'maps nothing when the importer fails before saving a note' do
      allow(review_importer).to receive(:execute).and_raise(StandardError, 'note failed')

      expect { execute_review }.to raise_error(StandardError, 'note failed')

      expect(mapping_for(:review, 9201)).to be_nil
    end

    it 'raises the importer error when the claim fails' do
      allow(review_importer).to receive(:imported_note).and_return(review_note)
      allow(review_importer).to receive(:execute).and_raise(StandardError, 'approval failed')
      allow(Import::Sync::ExternalObject).to receive(:record!).and_raise(ActiveRecord::StatementInvalid, 'claim failed')
      allow(Gitlab::ErrorTracking).to receive(:track_exception)

      expect { execute_review }.to raise_error(StandardError, 'approval failed')

      expect(Gitlab::ErrorTracking).to have_received(:track_exception)
        .with(an_instance_of(ActiveRecord::StatementInvalid), hash_including(provider_kind: :review))
    end

    it 'does not claim a claimed review note again when the importer fails' do
      mapping = map_record(review_note, kind: :review, provider_object_xid: 9201)
      mapping.update!(provider_updated_at: nil)
      allow(review_importer).to receive(:execute).and_raise(StandardError, 'approval failed')
      allow(Import::Sync::ExternalObject).to receive(:record!).and_call_original

      expect { execute_review }.to raise_error(StandardError, 'approval failed')

      expect(Import::Sync::ExternalObject).not_to have_received(:record!)
      expect(mapping.reload).to have_attributes(local_record: review_note, provider_updated_at: nil)
    end

    it 'adds only the approval for a claimed review note and versions the mapping' do
      map_record(review_note, kind: :review, provider_object_xid: 9201).update!(provider_updated_at: nil)

      execute_review

      expect(review_importer).to have_received(:execute).with(add_reviewer: false, add_review_note: false)
      expect(mapping_for(:review, 9201))
        .to have_attributes(local_record: review_note, provider_updated_at: submitted_at)
    end

    context 'when the attachments stage is enabled' do
      let(:attachments_importer) do
        instance_double(Gitlab::GithubImport::Importer::NoteAttachmentsImporter, execute: nil)
      end

      before do
        project.build_or_assign_import_data(data: { 'optional_stages' => { 'attachments_import' => true } }).save!
        allow(Gitlab::GithubImport::Importer::NoteAttachmentsImporter).to receive(:new).and_return(attachments_importer)
        allow(review_importer).to receive(:imported_note).and_return(review_note)
      end

      it 'rewrites attachment links of the review note' do
        execute_review

        expect(Gitlab::GithubImport::Importer::NoteAttachmentsImporter).to have_received(:new).with(
          an_object_having_attributes(record_type: 'Note', record_db_id: review_note.id), project, client,
          reuse_upload: nil, record_upload: an_instance_of(Proc)
        )
        expect(attachments_importer).to have_received(:execute)
        expect(mapping_for(:review, 9201))
          .to have_attributes(local_record: review_note, provider_updated_at: submitted_at)
      end

      it 'claims the review note when rewriting its attachment links fails' do
        allow(attachments_importer).to receive(:execute).and_raise(Gitlab::GithubImport::RateLimitError)

        expect { execute_review }.to raise_error(Gitlab::GithubImport::RateLimitError)

        expect(mapping_for(:review, 9201)).to have_attributes(local_record: review_note, provider_updated_at: nil)
      end

      it 'rewrites attachment links of a claimed review note and versions the mapping' do
        map_record(review_note, kind: :review, provider_object_xid: 9201).update!(provider_updated_at: nil)

        execute_review

        expect(review_importer).to have_received(:execute).with(add_reviewer: false, add_review_note: false)
        expect(Gitlab::GithubImport::Importer::NoteAttachmentsImporter).to have_received(:new).with(
          an_object_having_attributes(record_type: 'Note', record_db_id: review_note.id), project, client,
          reuse_upload: nil, record_upload: an_instance_of(Proc)
        )
        expect(mapping_for(:review, 9201))
          .to have_attributes(local_record: review_note, provider_updated_at: submitted_at)
      end
    end

    it 'rejects a review without a version time' do
      allow(review_representation).to receive(:version_timestamp).and_return(nil)

      expect { execute_review }.to raise_error(Import::Sync::Errors::ProviderObjectError, /update time/)
    end

    it 'does not update the note of a review it creates' do
      allow(review_importer).to receive(:imported_note).and_return(review_note)

      execute_review

      expect(review_importer).not_to have_received(:update_review_note!)
    end

    context 'when the review changed on GitHub since it was applied' do
      let(:version_timestamp) { updated_at }

      before do
        map_record(review_note, kind: :review, provider_object_xid: 9201, provider_updated_at: submitted_at)
      end

      it 'updates the mapped note without adding another one and versions the mapping by the new time' do
        execute_review

        expect(review_importer).to have_received(:execute).with(add_reviewer: false, add_review_note: false)
        expect(review_importer).to have_received(:update_review_note!).with(review_note)
        expect(mapping_for(:review, 9201))
          .to have_attributes(local_record: review_note, provider_updated_at: updated_at)
        expect(fence).to have_received(:verify!).once
      end

      it 'does not update the note when applying the review fails' do
        allow(review_importer).to receive(:execute).and_raise(StandardError, 'approval failed')

        expect { execute_review }.to raise_error(StandardError, 'approval failed')

        expect(review_importer).not_to have_received(:update_review_note!)
        expect(mapping_for(:review, 9201).provider_updated_at).to eq(submitted_at)
      end
    end

    context 'when a mapping was versioned by a GitHub updatedAt' do
      before do
        map_record(review_note, kind: :review, provider_object_xid: 9201, provider_updated_at: updated_at)
      end

      it 'does not apply the same review again from the REST path, which only has submitted_at' do
        execute_review

        expect(review_importer).not_to have_received(:execute)
        expect(review_importer).not_to have_received(:update_review_note!)
      end
    end

    context 'when a mapping was versioned by a REST submitted_at' do
      let(:version_timestamp) { submitted_at }

      before do
        map_record(review_note, kind: :review, provider_object_xid: 9201, provider_updated_at: submitted_at)
      end

      it 'does not apply the review again when GraphQL reports an updatedAt equal to it' do
        execute_review

        expect(review_importer).not_to have_received(:execute)
      end
    end

    context 'when the review was dismissed' do
      let(:dismissed) { true }
      let(:version_timestamp) { updated_at }
      let(:removal) { { merge_request: merge_request, author: author, dismissed_at: updated_at } }

      def later_review(overrides = {})
        { id: 9301, state: 'APPROVED', user: { id: 4, login: 'alice' }, submitted_at: submitted_at + 1.hour }
          .merge(overrides)
      end

      before do
        merge_request
      end

      it 'removes the approval, noting when the review was dismissed' do
        execute_review

        expect(approval_remover).to have_received(:execute).with(removal)
      end

      it 'removes the approval of a review that is not mapped yet, and maps nothing when it added no note' do
        expect { execute_review }.not_to change { Import::Sync::ExternalObject.count }

        expect(approval_remover).to have_received(:execute).with(removal)
      end

      it 'updates the mapped note and removes the approval' do
        map_record(review_note, kind: :review, provider_object_xid: 9201, provider_updated_at: submitted_at)

        execute_review

        expect(review_importer).to have_received(:update_review_note!).with(review_note)
        expect(approval_remover).to have_received(:execute).with(removal)
      end

      it 'does nothing for a merge request that is not there' do
        allow(review_representation).to receive(:merge_request_iid).and_return(404)

        expect { execute_review }.not_to raise_error

        expect(approval_remover).not_to have_received(:execute)
      end

      it 'leaves a review without an author to the remover, which ignores it' do
        allow(review_representation).to receive(:author).and_return(nil)

        execute_review(other_reviews: [later_review])

        expect(approval_remover).to have_received(:execute).with(removal.merge(author: nil))
      end

      context 'with the other reviews of the pull request' do
        it 'keeps the approval when the same user approved again later' do
          execute_review(other_reviews: [later_review])

          expect(approval_remover).not_to have_received(:execute)
        end

        it 'keeps the approval when another GitHub user mapped to the same GitLab user approved later' do
          allow(user_finder).to receive(:user_id_for).and_return(1)

          execute_review(other_reviews: [later_review(user: { id: 5, login: 'bob' })])

          expect(approval_remover).not_to have_received(:execute)
        end

        it 'removes the approval when a user mapped to another GitLab user approved later' do
          execute_review(other_reviews: [later_review(user: { id: 5, login: 'bob' })])

          expect(approval_remover).to have_received(:execute).with(removal)
        end

        it 'removes the approval when the same user approved only earlier' do
          execute_review(other_reviews: [later_review(submitted_at: submitted_at - 1.hour)])

          expect(approval_remover).to have_received(:execute).with(removal)
        end

        it 'counts a review submitted at the same time with a higher ID as later' do
          execute_review(other_reviews: [later_review(submitted_at: submitted_at, id: 9202)])

          expect(approval_remover).not_to have_received(:execute)
        end

        it 'does not count a review submitted at the same time with a lower ID as later' do
          execute_review(other_reviews: [later_review(submitted_at: submitted_at, id: 9200)])

          expect(approval_remover).to have_received(:execute).with(removal)
        end

        it 'does not count a later review that is not an approval' do
          execute_review(other_reviews: [later_review(state: 'COMMENTED'), later_review(state: 'DISMISSED')])

          expect(approval_remover).to have_received(:execute).with(removal)
        end

        it 'does not count a later approval by a deleted user' do
          execute_review(other_reviews: [later_review(user: nil)])

          expect(approval_remover).to have_received(:execute).with(removal)
        end

        it 'does not count a later review that was never submitted' do
          execute_review(other_reviews: [later_review(submitted_at: nil)])

          expect(approval_remover).to have_received(:execute).with(removal)
        end
      end

      it 'claims the review note before removing the approval, so a failure does not add it twice' do
        allow(review_importer).to receive(:imported_note).and_return(review_note)
        allow(approval_remover).to receive(:execute).and_raise(StandardError, 'removal failed')

        expect { execute_review }.to raise_error(StandardError, 'removal failed')

        expect(mapping_for(:review, 9201)).to have_attributes(local_record: review_note, provider_updated_at: nil)
      end

      it 'keeps the mapped review at its old version when removing the approval fails' do
        map_record(review_note, kind: :review, provider_object_xid: 9201, provider_updated_at: submitted_at)
        allow(approval_remover).to receive(:execute).and_raise(StandardError, 'removal failed')

        expect { execute_review }.to raise_error(StandardError, 'removal failed')

        expect(mapping_for(:review, 9201).provider_updated_at).to eq(submitted_at)
      end
    end

    it 'does not remove the approval of a review that is not dismissed' do
      execute_review

      expect(approval_remover).not_to have_received(:execute)
    end
  end

  describe '#review_comment_discussion_id' do
    let(:merge_request) { create(:merge_request, source_project: project, target_project: project) }

    it 'returns the discussion of the mapped review comment' do
      diff_note = create(:legacy_diff_note_on_merge_request, project: project, noteable: merge_request)
      map_record(diff_note, kind: :review_comment, provider_object_xid: 9101)

      expect(service.review_comment_discussion_id(9101)).to eq(diff_note.discussion_id)
    end

    it 'returns nil for a review comment that is not mapped' do
      expect(service.review_comment_discussion_id(9101)).to be_nil
    end
  end

  context 'when a source user is reassigned to a real user between passes',
    :clean_gitlab_redis_shared_state do
    let(:github_author) { { id: 501, login: 'source-author' } }
    let(:first_updated_at) { Time.zone.parse('2026-08-25 10:00:00') }
    let(:second_updated_at) { Time.zone.parse('2026-08-25 11:00:00') }
    let(:real_user) { create(:user) }
    let(:group) { create(:group) }
    let(:github_project) do
      create(:project, group: group, import_type: 'github', import_url: 'https://github.com/example/connected.git')
    end

    let(:repository) { create(:import_sync_repository, :oauth, project: github_project) }

    let!(:source_user) do
      create(
        :import_source_user,
        namespace: group,
        source_user_identifier: github_author[:id].to_s,
        placeholder_user: create(:user, :import_user)
      )
    end

    def issue_representation(updated_at)
      Gitlab::GithubImport::Representation::Issue.from_api_response(
        {
          id: 101,
          number: 4,
          title: 'Issue',
          body: 'Body',
          state: 'open',
          milestone: nil,
          assignees: [],
          labels: [],
          user: github_author,
          created_at: 2.days.ago,
          updated_at: updated_at,
          pull_request: nil
        },
        { work_item_type_id: build(:work_item_system_defined_type, :issue).id }
      )
    end

    before do
      project.build_or_assign_import_data(data: { user_contribution_mapping_enabled: true }).save!
      allow(client).to receive_messages(web_endpoint: 'https://github.com/', user: { id: 501, login: 'source-author' })
      allow(Gitlab::GithubImport::Importer::IssueImporter).to receive(:new).and_call_original
    end

    it 'updates the record to the real user and pushes no new placeholder reference' do
      service.execute(
        kind: :issue, provider_object: { id: 101 }, representation: issue_representation(first_updated_at)
      )

      issue = project.issues.find_by_iid(4)
      expect(issue.author_id).to eq(source_user.placeholder_user_id)
      expect(project.placeholder_reference_store.count).to eq(1)

      project.placeholder_reference_store.clear!
      source_user.update!(status: Import::SourceUser::STATUSES[:completed], reassign_to_user: real_user)

      service.execute(
        kind: :issue, provider_object: { id: 101 }, representation: issue_representation(second_updated_at)
      )

      expect(issue.reload.author_id).to eq(real_user.id)
      expect(project.placeholder_reference_store.count).to eq(0)
    end
  end

  context 'when the assignees of a pull request change on GitHub', :clean_gitlab_redis_shared_state do
    let(:group) { create(:group) }
    let(:github_project) do
      create(:project, group: group, import_type: 'github', import_url: 'https://github.com/example/connected.git')
    end

    let(:repository) { create(:import_sync_repository, :oauth, project: github_project) }
    let(:alice) { { id: 501, login: 'alice' } }
    let(:bob) { { id: 502, login: 'bob' } }
    let(:merge_request) do
      create(:merge_request, source_project: github_project, target_project: github_project, iid: 7,
        imported_from: :github)
    end

    let!(:alice_source_user) { create_source_user(alice) }
    let!(:bob_source_user) { create_source_user(bob) }

    def create_source_user(github_user)
      create(
        :import_source_user,
        namespace: group,
        source_user_identifier: github_user[:id].to_s,
        placeholder_user: create(:user, :import_user)
      )
    end

    def sync_pull_request(assignees, updated_at:)
      representation = Gitlab::GithubImport::Representation::PullRequest.from_api_response(
        {
          id: 8001, number: 7, title: 'Pull request', state: 'open', assignees: assignees,
          head: { ref: 'feature', sha: 'a' * 40 }, base: { ref: 'master', sha: 'b' * 40 },
          created_at: 2.days.ago, updated_at: updated_at
        }
      )

      service.execute(kind: :pull_request, provider_object: { id: 8001 }, representation: representation)
      merge_request.reload.assignees
    end

    before do
      github_project.build_or_assign_import_data(data: { user_contribution_mapping_enabled: true }).save!
      map_record(merge_request, kind: :pull_request, provider_object_xid: 8001)
      allow(client).to receive(:web_endpoint).and_return('https://github.com/')
      allow(Gitlab::GithubImport::Importer::PullRequestImporter).to receive(:new).and_wrap_original do |original, *args|
        original.call(*args).tap do |importer|
          allow(importer).to receive_messages(
            import_attributes: pull_request_attributes_for_sync(args.first),
            insert_git_data: nil
          )
        end
      end
    end

    def pull_request_attributes_for_sync(representation)
      { iid: 7, title: 'Pull request', state_id: MergeRequest.available_states[:opened],
        updated_at: representation.updated_at, imported_from: Import::HasImportSource::IMPORT_SOURCES[:github] }
    end

    context 'when the license allows multiple merge request assignees' do
      before do
        stub_licensed_features(multiple_merge_request_assignees: true)
      end

      it 'adds, removes and clears assignees' do
        expect(sync_pull_request([alice, bob], updated_at: 3.hours.ago).map(&:id))
          .to contain_exactly(alice_source_user.placeholder_user_id, bob_source_user.placeholder_user_id)

        expect(sync_pull_request([bob], updated_at: 2.hours.ago).map(&:id))
          .to contain_exactly(bob_source_user.placeholder_user_id)

        expect(sync_pull_request([], updated_at: 1.hour.ago)).to be_empty
      end
    end

    context 'when the license allows one merge request assignee' do
      before do
        stub_licensed_features(multiple_merge_request_assignees: false)
      end

      it 'keeps the first assignee and clears it when GitHub has none' do
        expect(sync_pull_request([alice, bob], updated_at: 3.hours.ago).map(&:id))
          .to contain_exactly(alice_source_user.placeholder_user_id)

        expect(sync_pull_request([], updated_at: 1.hour.ago)).to be_empty
      end
    end
  end
end
