# frozen_string_literal: true

require 'fast_spec_helper'
require 'webmock/rspec'
require_relative '../../../scripts/lib/memory_metric_mr_note'
require_relative '../../../scripts/lib/memory_metric_report'

RSpec.describe MemoryMetricMrNote, feature_category: :tooling do
  subject(:note) { described_class.new(report) }

  let(:report) do
    instance_double(
      MemoryMetricReport,
      metric_name: 'test_memory_mb', warn?: warns, change: change, summary: "Test memory\n\nWARNING\n"
    )
  end

  let(:warns) { true }
  let(:change) { 40.0 }
  let(:token) { 'secret-token' }
  let(:notes_url) { 'https://gitlab.example.com/api/v4/projects/278964/merge_requests/123/notes' }
  let(:marker) { '<!-- memory-metric-warning:test_memory_mb -->' }
  let(:existing_notes) { [{ 'id' => 1, 'body' => 'Unrelated note' }] }

  let(:env) do
    {
      'PROJECT_TOKEN_FOR_CI_SCRIPTS_API_USAGE' => token,
      'CI_MERGE_REQUEST_IID' => '123',
      'CI_MERGE_REQUEST_PROJECT_ID' => '278964',
      'CI_API_V4_URL' => 'https://gitlab.example.com/api/v4',
      'CI_DEFAULT_BRANCH' => 'master',
      'CI_JOB_NAME' => 'memory-on-boot',
      'CI_JOB_URL' => 'https://gitlab.example.com/gitlab-org/gitlab/-/jobs/456'
    }
  end

  before do
    stub_const('ENV', env)

    stub_request(:get, "#{notes_url}?per_page=100&page=1").to_return(status: 200, body: existing_notes.to_json)
    stub_request(:get, "#{notes_url}?per_page=100&page=2").to_return(status: 200, body: '[]')
    stub_request(:post, notes_url).to_return(status: 201, body: '{}')
    stub_request(:put, "#{notes_url}/2").to_return(status: 200, body: '{}')
  end

  describe '#post' do
    it 'creates a note with the summary when there is no note yet' do
      expect(note.post).to eq(:created)

      expected_body = a_string_starting_with(marker).and(
        a_string_including(
          'The `memory-on-boot` job suggests the changes in this merge request notably increase',
          'memory use compared with `master`',
          "```plaintext\nTest memory\n\nWARNING\n```",
          '[job](https://gitlab.example.com/gitlab-org/gitlab/-/jobs/456)',
          'retry the job'
        )
      )

      expect(WebMock).to have_requested(:post, notes_url)
        .with(headers: { 'PRIVATE-TOKEN' => token }, body: hash_including('body' => expected_body))
    end

    context 'when an earlier pipeline already posted a note' do
      let(:existing_notes) { [{ 'id' => 1, 'body' => 'Unrelated note' }, { 'id' => 2, 'body' => "#{marker}\nOld" }] }

      it 'updates that note' do
        expect(note.post).to eq(:updated)

        expect(WebMock).to have_requested(:put, "#{notes_url}/2")
        expect(WebMock).not_to have_requested(:post, notes_url)
      end
    end

    context 'when the note is on a later page' do
      before do
        stub_request(:get, "#{notes_url}?per_page=100&page=2")
          .to_return(status: 200, body: [{ 'id' => 2, 'body' => "#{marker}\nOld" }].to_json)
      end

      it 'finds and updates it' do
        expect(note.post).to eq(:updated)
      end
    end

    context 'without a warning' do
      let(:warns) { false }
      let(:change) { 3.0 }
      let(:warning_note) { { 'id' => 2, 'body' => "#{marker}\n:warning: The job suggests an increase" } }

      it 'does nothing when there is no earlier warning' do
        expect(note.post).to be_nil
        expect(WebMock).not_to have_requested(:put, /#{notes_url}/o)
        expect(WebMock).not_to have_requested(:post, notes_url)
      end

      context 'when an earlier pipeline warned' do
        let(:existing_notes) { [warning_note] }

        it 'updates the note to say the job no longer warns' do
          expect(note.post).to eq(:cleared)

          expected_body = a_string_starting_with(marker).and(
            a_string_including('no longer suggests', "```plaintext\nTest memory\n\nWARNING\n```")
          )
          expect(WebMock).to have_requested(:put, "#{notes_url}/2").with(body: hash_including('body' => expected_body))
        end
      end

      context 'when the note already says the job no longer warns' do
        let(:existing_notes) { [{ 'id' => 2, 'body' => "#{marker}\n:white_check_mark: No longer warns" }] }

        it 'leaves it' do
          expect(note.post).to be_nil
          expect(WebMock).not_to have_requested(:put, /#{notes_url}/o)
        end
      end

      context 'without a default branch result to compare with' do
        let(:change) { nil }
        let(:existing_notes) { [warning_note] }

        it 'leaves the note without looking it up' do
          expect(note.post).to be_nil
          expect(WebMock).not_to have_requested(:any, /#{notes_url}/o)
        end
      end
    end

    context 'when not in a merge request pipeline' do
      let(:env) { super().except('CI_MERGE_REQUEST_IID') }

      it 'does nothing' do
        expect(note.post).to be_nil
        expect(WebMock).not_to have_requested(:any, /#{notes_url}/o)
      end
    end

    context 'without a token' do
      let(:token) { '' }

      it 'does nothing' do
        expect(note.post).to be_nil
        expect(WebMock).not_to have_requested(:any, /#{notes_url}/o)
      end
    end

    context 'when the API request fails' do
      before do
        stub_request(:post, notes_url).to_return(status: 403)
      end

      it 'warns without failing' do
        expect { expect(note.post).to be_nil }
          .to output("Could not post the memory warning on the merge request (HTTP 403)\n").to_stderr
      end
    end

    context 'when the request raises an error' do
      before do
        stub_request(:get, "#{notes_url}?per_page=100&page=1").to_raise(SocketError.new("failed for #{token}"))
      end

      it 'warns with the error class only, so the token is never logged' do
        expect { expect(note.post).to be_nil }
          .to output("Could not post the memory warning on the merge request (SocketError)\n").to_stderr
      end
    end
  end
end
