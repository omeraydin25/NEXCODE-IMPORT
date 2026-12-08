# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::Catalog::SoftwareFactories::PublishService, :aggregate_failures,
  :use_clean_rails_memory_store_caching, :clean_gitlab_redis_shared_state, feature_category: :dap_triggers do
  include ExclusiveLeaseHelpers

  let_it_be(:project) { create(:project, name: 'Delivery') }
  let_it_be(:user) { create(:user) }

  let(:path) { Gitlab::Ai::DapFactory::Configuration::PATH }
  let(:newrev) { 'newrev' }
  let(:head) { newrev }
  let(:content) { "schema: 2\nname: Delivery factory\n" }
  let(:allowed) { true }
  let(:sync_result) { Ai::DapFactory::SyncResult.for(project) }
  let(:factory_items) { Ai::Catalog::Item.for_project(project).with_item_type('software_factory') }

  subject(:execute) { described_class.new(project: project, current_user: user, newrev: newrev).execute }

  before do
    allow(Ability).to receive(:allowed?).and_call_original
    allow(Ability).to receive(:allowed?).with(user, :publish_ai_catalog_software_factory, project).and_return(allowed)
    allow(project.repository).to receive(:commit).and_return(head && instance_double(Commit, id: head))
    stub_file(content)
  end

  def stub_file(content)
    allow(project.repository).to receive(:blob_at)
      .with(newrev, path, limit: Gitlab::Ai::DapFactory::Schema::READ_LIMIT)
      .and_return(content && instance_double(Blob, data: content))
  end

  def stub_blobs(head_id:, newrev_id:)
    blobs = [[head, head_id], [newrev, newrev_id]].map do |commit_id, blob_id|
      instance_double(Gitlab::Git::Blob, commit_id: commit_id, id: blob_id)
    end

    allow(project.repository).to receive(:blobs_at)
      .with([[head, path], [newrev, path]], blob_size_limit: 0).and_return(blobs)
  end

  def save_earlier_result
    Ai::DapFactory::SyncResult.new(status: 'invalid', commit_sha: 'earlier', synced_at: Time.current).save(project) # rubocop:disable Rails/SaveBang -- not an ActiveRecord save
  end

  def create_owner_item(content:, name: 'Delivery factory', visibility: :private)
    create(:ai_catalog_software_factory, project: project, name: name, description: 'Old', visibility: visibility,
      versions: build_list(:ai_catalog_software_factory_version, 1, :released, item: nil, version: '1.0.0',
        definition: stored(content)))
  end

  def stored(content)
    configuration = Gitlab::Ai::DapFactory::ProjectConfiguration::Parsers.parse(content).configuration
    checked = Gitlab::Ai::DapFactory::ProjectConfiguration::DefinitionChecker.new(configuration).check.configuration
    Gitlab::Ai::DapFactory::ProjectConfiguration::V2::Parser.dump(checked)
  end

  def expect_failed(reason, message)
    expect(execute).to be_error
    expect(execute.reason).to eq(reason)
    expect(sync_result).to have_attributes(status: 'failed', commit_sha: newrev)
    expect(sync_result.errors).to contain_exactly(hash_including('message' => message))
  end

  def expect_synced
    expect(sync_result).to have_attributes(status: 'synced', commit_sha: newrev, errors: [])
  end

  def expect_file_not_read
    expect(project.repository).not_to receive(:blob_at)
    expect(Ai::Catalog::SoftwareFactories::FileValidator).not_to receive(:new)
  end

  def expect_invalid(*codes)
    expect(execute).to be_error
    expect(execute.reason).to eq(:invalid)
    expect(sync_result).to have_attributes(status: 'invalid', commit_sha: newrev)
    expect(sync_result.errors.pluck('code')).to match_array(codes)
  end

  context 'when the project has no factory item' do
    it 'creates a private item with a released 1.0.0 version of the file, and saves a synced result' do
      save_earlier_result

      expect { execute }.to change { factory_items.count }.by(1)
        .and not_change { Ai::Catalog::ItemConsumer.count }
        .and not_change { Ai::FlowTrigger.count }

      item = factory_items.first
      expect(execute).to be_success
      expect(execute.payload).to include(item: item, created: true, unchanged: false, superseded: false)
      expect(item).to have_attributes(name: 'Delivery factory', description: 'Software Factory for Delivery',
        visibility: 'private')
      expect(item.latest_released_version).to eq(item.latest_version)
      expect(item.latest_version).to have_attributes(version: '1.0.0',
        definition: stored(content), created_by: user)
      expect_synced
    end
  end

  context 'when the project has a factory item' do
    let!(:owner_item) { create_owner_item(content: "schema: 2\nname: Delivery factory\n# old\n") }
    let(:content) { "schema: 2\nname: New name\ndescription: Ships it\nvisibility: restricted\n" }

    it 'releases a new version of the changed file and takes the values from the file' do
      expect { execute }.to change { owner_item.versions.count }.by(1)

      owner_item.reload
      expect(execute.payload).to include(item: owner_item, created: false, unchanged: false)
      expect(owner_item).to have_attributes(name: 'New name', description: 'Ships it', visibility: 'restricted')
      expect(owner_item.latest_released_version).to have_attributes(version: '1.1.0',
        definition: stored(content))
    end

    context 'when the file is the same' do
      let!(:owner_item) { create_owner_item(content: content) }

      it 'publishes nothing and saves a synced result' do
        save_earlier_result

        expect { execute }.not_to change { owner_item.versions.count }
        expect(execute).to be_success
        expect(execute.payload).to include(unchanged: true)
        expect_synced
      end
    end

    context 'when the file changes only keys that the item does not store' do
      let!(:owner_item) { create_owner_item(content: "schema: 2\nname: Delivery factory\ndescription: Old\n") }
      let(:content) { "schema: 2\nname: Delivery factory\ndescription: Old\nstages: {}\n" }

      it 'releases a new version' do
        expect { execute }.to change { owner_item.versions.count }.by(1)
        expect(execute.payload).to include(unchanged: false)
      end
    end

    context 'when a restricted factory used outside the project becomes private' do
      let!(:owner_item) do
        create_owner_item(content: "schema: 2\nname: Delivery factory\n# old\n", visibility: :restricted)
      end

      let(:content) { "schema: 2\nname: Delivery factory\nvisibility: private\n" }

      before do
        # Saved without validation: only the consumer's existence matters here, not how it was enabled.
        build(:ai_catalog_item_consumer, project: create(:project), item: owner_item).save!(validate: false)
      end

      it 'publishes nothing and saves the item error' do
        expect { execute }.not_to change { owner_item.versions.count }
        expect_invalid('invalid_item')
      end
    end

    context 'when the item has reached its version limit' do
      before do
        stub_const('Ai::Catalog::Item::VERSIONS_LIMIT', 1)
      end

      it 'publishes nothing and saves the item error' do
        expect { execute }.not_to change { owner_item.versions.count }
        expect_invalid('invalid_item')
      end
    end

    context 'when the file was removed' do
      let(:content) { nil }

      it 'keeps the factory' do
        expect { execute }.not_to change { owner_item.versions.count }
        expect_failed(:file_removed, 'The file was removed. The published Software Factory stays as it is.')
      end
    end
  end

  context 'when a later push changed the file' do
    let(:head) { 'head' }

    before do
      stub_blobs(head_id: 'later-blob', newrev_id: 'blob')
    end

    it 'publishes nothing and saves no result' do
      expect { execute }.not_to change { factory_items.count }
      expect(execute).to be_success
      expect(execute.payload).to include(superseded: true)
      expect(sync_result).to be_nil
    end

    context 'when the user cannot publish the factory' do
      let(:allowed) { false }

      it 'skips it without overwriting the result of the later push' do
        expect(execute.payload).to include(superseded: true)
        expect(sync_result).to be_nil
      end
    end
  end

  context 'when a later push did not touch the file' do
    let(:head) { 'head' }

    before do
      stub_blobs(head_id: 'blob', newrev_id: 'blob')
    end

    it 'publishes the file' do
      expect { execute }.to change { factory_items.count }.by(1)
    end
  end

  context 'when the default branch has no commits' do
    let(:head) { nil }

    it 'publishes nothing' do
      expect { execute }.not_to change { factory_items.count }
      expect(execute.payload).to include(superseded: true)
    end
  end

  context 'when the flag is off' do
    before do
      stub_feature_flags(ai_catalog_dap_factories: false)
    end

    it 'publishes nothing, without reading the file' do
      expect_file_not_read

      expect { execute }.not_to change { factory_items.count }
      expect_failed(:unavailable, 'Publishing a Software Factory is not available for this project.')
    end
  end

  context 'when the user cannot publish the factory' do
    let(:allowed) { false }

    it 'publishes nothing, without reading the file' do
      expect_file_not_read

      expect { execute }.not_to change { factory_items.count }
      expect_failed(:forbidden,
        'Nothing was published. The person who pushed does not have permission to publish a Software Factory.')
    end
  end

  context 'when the file was removed and there is no factory' do
    let(:content) { nil }

    it 'publishes nothing' do
      expect_failed(:file_removed, 'The file was removed. Nothing was published.')
    end
  end

  context 'when the file is not valid' do
    using RSpec::Parameterized::TableSyntax

    where(:content, :code) do
      "schema: 1\nname: Delivery\n"         | 'schema_required'
      "name: Delivery\n"                    | 'schema_required'
      "schema: 3\nname: Delivery\n"         | 'unsupported_schema'
      "schema: two\nname: Delivery\n"       | 'invalid_schema'
      "schema: 2\nname: [\n"                | 'invalid_yaml'
      "schema: 2\n"                         | 'missing_name'
      "schema: 2\nname: Delivery\nstages: { build: { enabled: true, manual: true } }\n" | 'missing_status'
      "schema: 2\nname: Delivery\nstatus: { build: Shipped }\nstages: { build: { enabled: true, manual: true } }\n" |
        'unknown_status'
      "schema: 2\nname: Delivery\nvisibility: public\n" | 'invalid_item'
      "schema: 2\nname: #{'a' * Gitlab::Ai::DapFactory::Schema::MAX_BYTES}" | 'too_large'
    end

    with_them do
      it 'publishes nothing and saves the errors' do
        expect { execute }.not_to change { factory_items.count }
        expect_invalid(code)
      end
    end
  end

  context 'when saving fails' do
    before do
      allow_next_instance_of(Ai::Catalog::Item) do |item|
        allow(item).to receive(:save!).and_raise(ActiveRecord::RecordInvalid.new(item))
      end
    end

    it 'saves the failure' do
      expect(execute).to be_error
      expect(execute.reason).to eq(:failed)
      expect(sync_result).to have_attributes(status: 'failed')
    end
  end

  describe 'audit events' do
    def expect_audit_events(event_name, messages)
      events = AuditEventReader.last(messages.size)
      item = factory_items.first

      events.zip(messages).each do |event, message|
        expect(event).to have_attributes(author: user, entity_type: 'Project', entity_id: project.id,
          target_details: "#{item.name} (ID: #{item.id})")
        expect(event.details).to include(event_name: event_name, custom_message: message,
          target_type: 'Ai::Catalog::Item')
      end
    end

    it 'records the first publish' do
      expect { execute }.to change { AuditEventReader.count }.by(2)

      expect_audit_events('create_ai_catalog_software_factory',
        ['Created a new private AI Software Factory', 'Released version 1.0.0 of AI Software Factory'])
    end

    context 'when a new version is published' do
      before do
        create_owner_item(content: "schema: 2\nname: Delivery factory\n# old\n")
      end

      let(:content) { "schema: 2\nname: New name\ndescription: Ships it\nvisibility: restricted\n" }

      it 'records what changed and the released version' do
        expect { execute }.to change { AuditEventReader.count }.by(3)

        expect_audit_events('update_ai_catalog_software_factory', [
          'Updated AI Software Factory: Changed name, Changed description',
          'Made AI Software Factory restricted',
          'Released version 1.1.0 of AI Software Factory'
        ])
      end
    end

    context 'when nothing is published' do
      using RSpec::Parameterized::TableSyntax

      where(:case_name, :content, :existing_content) do
        'the file is the same' | "schema: 2\nname: Delivery factory\n" | "schema: 2\nname: Delivery factory\n"
        'the file is invalid'  | "schema: 1\nname: Delivery\n" | nil
      end

      with_them do
        before do
          create_owner_item(content: existing_content) if existing_content
        end

        it 'records nothing' do
          expect { execute }.not_to change { AuditEventReader.count }
        end
      end
    end

    context 'when saving fails' do
      before do
        allow_next_instance_of(Ai::Catalog::Item) do |item|
          allow(item).to receive(:save!).and_raise(ActiveRecord::RecordInvalid.new(item))
        end
      end

      it 'records nothing' do
        expect { execute }.not_to change { AuditEventReader.count }
      end
    end
  end

  context 'when another Sync or Publish holds the lease' do
    before do
      stub_exclusive_lease_taken(Ai::DapFactory::WriterLease.key(project),
        timeout: Ai::DapFactory::WriterLease::LEASE_TTL)
    end

    it 'does nothing' do
      expect { execute }.not_to change { factory_items.count }
      expect(execute.reason).to eq(:lease_taken)
      expect(sync_result).to be_nil
    end
  end
end
