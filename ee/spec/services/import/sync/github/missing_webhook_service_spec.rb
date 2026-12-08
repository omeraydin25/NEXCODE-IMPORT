# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Import::Sync::Github::MissingWebhookService, feature_category: :importers do
  let_it_be(:project) { create(:project, :import_started) }

  let(:error_source) { 'Some::Caller' }
  let(:exception) { Octokit::Forbidden.new(status: 403, body: 'raw GitHub response') }

  subject(:service) { described_class.new(project, error_source: error_source) }

  describe '#execute' do
    it 'logs a warning without the raw GitHub response' do
      expect(Gitlab::GithubImport::Logger).to receive(:warn).with(
        hash_including(
          Labkit::Fields::LOG_MESSAGE => 'could not create GitHub webhook, ' \
            'sync repository stays connected without a webhook',
          Labkit::Fields::GL_PROJECT_ID => project.id,
          Labkit::Fields::ERROR_TYPE => 'Octokit::Forbidden',
          error_source: error_source
        )
      )

      service.execute(exception)
    end

    it 'records a non-fatal import failure that is not sent to error tracking' do
      expect(Gitlab::ErrorTracking).not_to receive(:track_exception)
      expect(Gitlab::Import::ImportFailureService).to receive(:track).with(
        hash_including(
          project_id: project.id,
          exception: an_instance_of(described_class::Error),
          error_source: error_source,
          fail_import: false,
          capture_exception: false
        )
      ).and_call_original

      expect { service.execute(exception) }
        .to change { project.import_failures.count }.by(1)
        .and not_change { project.reload.import_status }
    end

    it 'records a user-facing message instead of the raw GitHub response' do
      service.execute(exception)

      failure = project.import_failures.last
      expect(failure.exception_class).to eq(described_class::Error.name)
      expect(failure.exception_message).to include('GitHub did not allow creating a webhook')
      expect(failure.exception_message).not_to include('raw GitHub response')
    end

    it 'returns the user-facing message' do
      expect(service.execute(exception)).to include('GitHub did not allow creating a webhook')
    end

    context 'when no import failure is to be recorded' do
      subject(:service) { described_class.new(project, error_source: error_source, record_failure: false) }

      it 'logs the warning and returns the message without recording a failure' do
        expect(Gitlab::GithubImport::Logger).to receive(:warn)
          .with(hash_including(error_source: error_source))
        expect(Gitlab::Import::ImportFailureService).not_to receive(:track)

        expect { expect(service.execute(exception)).to include('GitHub did not allow') }
          .not_to change { project.import_failures.count }
      end
    end
  end
end
