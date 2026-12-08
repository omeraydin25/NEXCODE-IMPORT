# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Cleanup::RemoteUploads, feature_category: :duo_agent_platform do
  let_it_be(:session_file) { create(:duo_workflows_session_file) }

  # Built from the uploader, so a change to its path format fails here.
  let(:session_file_key) do
    File.join(session_file.file.store_dir(ObjectStorage::Store::REMOTE), session_file.read_attribute(:file))
  end

  let(:tracked_file) { double(key: session_file_key) }
  let(:other_filename) { double(key: "ai/duo_workflows/session_file/file/#{session_file.id}/other.png") }
  let(:deleted_row) { double(key: "ai/duo_workflows/session_file/file/#{non_existing_record_id}/dk.png") }

  let(:directory) { double(files: [tracked_file, other_filename, deleted_row]) }

  before do
    stub_uploads_object_storage(FileUploader)

    allow(::Fog::Storage).to receive(:new).and_return(double(directories: double(new: directory)))
  end

  it 'keeps session files that have a row and moves the others' do
    expect(tracked_file).not_to receive(:copy)
    expect(tracked_file).not_to receive(:destroy)
    expect(other_filename).to receive(:copy)
    expect(other_filename).to receive(:destroy)
    expect(deleted_row).to receive(:copy)
    expect(deleted_row).to receive(:destroy)

    described_class.new.run!(dry_run: false)
  end

  it 'logs a session file with a row as tracked' do
    logger = Logger.new(nil)
    allow(logger).to receive(:info)
    allow(logger).to receive(:warn)

    expect(logger).to receive(:debug).with(hash_including(file_path: session_file_key, is_tracked: true))

    described_class.new(logger: logger).run!
  end
end
