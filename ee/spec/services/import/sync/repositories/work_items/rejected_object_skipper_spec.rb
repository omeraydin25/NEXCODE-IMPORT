# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Import::Sync::Repositories::WorkItems::RejectedObjectSkipper, :prometheus,
  :clean_gitlab_redis_shared_state, feature_category: :importers do
  let_it_be(:repository) { create(:import_sync_repository) }

  let(:provider_object) { { id: 123, number: 7 } }

  subject(:skipper) { described_class.new(repository) }

  def skip_object(kind: :release, &block)
    block ||= -> { :applied }

    skipper.execute(kind: kind, provider_object: provider_object, &block)
  end

  def skipped_counter
    Gitlab::Metrics.counter(:gitlab_import_sync_skipped_objects_total, 'test')
  end

  def skipped_count(kind)
    skipped_counter.get(kind: kind)
  end

  # @note Queried directly: the let_it_be project would keep its association loaded across examples.
  def import_failures
    ImportFailure.where(project_id: repository.project_id)
  end

  it 'returns the value of the block when nothing is rejected' do
    expect(skip_object).to eq(:applied)
    expect(skipped_counter.values).to be_empty
  end

  context 'when GitLab rejects the object' do
    let(:invalid_release) { Release.new.tap { |release| release.errors.add(:name, 'is too long') } }

    it 'skips the object, logs it and counts it' do
      expect(Gitlab::GithubImport::Logger).to receive(:warn).with(
        message: 'skipping GitHub object that GitLab rejected',
        import_sync_repository_id: repository.id,
        Labkit::Fields::GL_PROJECT_ID => repository.project_id,
        Labkit::Fields::ERROR_TYPE => 'ActiveRecord::RecordInvalid',
        kind: :release,
        provider_object_xid: 123,
        errors: ['Name is too long']
      )

      result = skip_object { raise ActiveRecord::RecordInvalid, invalid_release }

      expect(result).to be_nil
      expect(skipped_count(:release)).to eq(1)
    end

    it 'counts each kind on its own' do
      skip_object(kind: :issue) { raise ActiveRecord::RecordInvalid, invalid_release }
      skip_object(kind: :issue_comment) { raise ActiveRecord::RecordInvalid, invalid_release }
      skip_object(kind: :issue) { raise ActiveRecord::RecordInvalid, invalid_release }

      expect(skipped_count(:issue)).to eq(2)
      expect(skipped_count(:issue_comment)).to eq(1)
    end

    it 'identifies a pull request by its number, as the listed issue id is not the pull request id' do
      expect(Gitlab::GithubImport::Logger).to receive(:warn).with(
        hash_including(kind: :pull_request, provider_number: 7)
      ) { |payload| expect(payload).not_to include(:provider_object_xid) }

      skip_object(kind: :pull_request) { raise ActiveRecord::RecordInvalid, invalid_release }
    end

    describe 'import failure' do
      let(:rejection) { ActiveRecord::RecordInvalid.new(invalid_release) }

      def skip_and_record(kind, provider_object, merge_request_iid: nil)
        skipper.execute(kind: kind, provider_object: provider_object, merge_request_iid: merge_request_iid) do
          raise rejection
        end

        import_failures.last
      end

      where(:kind, :provider_object, :merge_request_iid, :external_identifiers) do
        [
          [:issue, { id: 101, number: 4, title: 'Issue' }, nil,
            { 'object_type' => 'issue', 'iid' => 4, 'title' => 'Issue' }],
          [:pull_request, { id: 102, number: 5, title: 'Pull request' }, nil,
            { 'object_type' => 'pull_request', 'iid' => 5, 'title' => 'Pull request' }],
          [:issue_comment, { id: 303, html_url: 'https://github.com/o/r/issues/4#issuecomment-303' }, nil,
            { 'object_type' => 'note', 'note_id' => 303, 'noteable_type' => 'Issue', 'noteable_iid' => 4 }],
          [:issue_comment, { id: 304, html_url: 'https://github.com/o/r/pull/5#issuecomment-304' }, nil,
            { 'object_type' => 'note', 'note_id' => 304, 'noteable_type' => 'MergeRequest', 'noteable_iid' => 5 }],
          [:review_comment, { id: 404, html_url: 'https://github.com/o/r/pull/5#discussion_r404' }, nil,
            { 'object_type' => 'diff_note', 'note_id' => 404, 'noteable_iid' => 5 }],
          [:review, { id: 505 }, 5,
            { 'object_type' => 'pull_request_review', 'review_id' => 505, 'merge_request_iid' => 5 }],
          [:release, { id: 601, tag_name: 'v1.0' }, nil, { 'object_type' => 'release', 'tag' => 'v1.0' }]
        ]
      end

      with_them do
        it 'records it with the identifiers the GitHub failures list reads' do
          failure = skip_and_record(kind, provider_object, merge_request_iid: merge_request_iid)

          expect(failure).to have_attributes(
            source: described_class.name,
            exception_class: 'Import::Sync::Errors::RejectedObjectError',
            exception_message: 'Validation failed: Name is too long',
            retry_count: nil,
            external_identifiers: external_identifiers
          )
        end
      end

      it 'does not send the expected rejection to error tracking' do
        expect(Gitlab::ErrorTracking).not_to receive(:track_exception)

        skip_and_record(:release, { id: 601, tag_name: 'v1.0' })
      end

      it 'records an object rejected again on a later pass only once' do
        release = { id: 601, tag_name: 'v1.0' }

        expect do
          2.times { skip_and_record(:release, release) }
        end.to change { import_failures.count }.by(1)
      end

      it 'records each rejected object' do
        expect do
          skip_and_record(:release, { id: 601, tag_name: 'v1.0' })
          skip_and_record(:release, { id: 602, tag_name: 'v2.0' })
        end.to change { import_failures.count }.by(2)
      end

      it 'records an object that an initial import failure already lists' do
        ImportFailure.create!(
          project_id: repository.project_id,
          source: 'Gitlab::GithubImport::Importer::ReleasesImporter',
          external_identifiers: { object_type: 'release', tag: 'v1.0' }
        )

        expect { skip_and_record(:release, { id: 601, tag_name: 'v1.0' }) }
          .to change { import_failures.count }.by(1)
      end

      describe 'recorded failure cache' do
        let(:release) { { id: 601, tag_name: 'v1.0' } }

        def failure_checks(&block)
          ActiveRecord::QueryRecorder.new(&block).log.grep(/SELECT 1 AS one FROM "import_failures"/)
        end

        def cache_keys
          Gitlab::Redis::SharedState.with { |redis| redis.scan_each(match: '*rejected-object-failures*').to_a }
        end

        def clear_cache
          keys = cache_keys
          Gitlab::Redis::SharedState.with { |redis| redis.del(*keys) } if keys.any?
        end

        it 'does not query the import failures again for an object already recorded' do
          expect(failure_checks { skip_and_record(:release, release) }).not_to be_empty
          expect(failure_checks { skip_and_record(:release, release) }).to be_empty
        end

        it 'keeps the cached result for 24 hours from when it was written' do
          skip_and_record(:release, release)

          ttls = Gitlab::Redis::SharedState.with { |redis| cache_keys.map { |key| redis.ttl(key) } }

          expect(ttls).to contain_exactly(be_within(5).of(24.hours.to_i))
        end

        it 'does not extend the cached result when it reads it' do
          skip_and_record(:release, release)
          Gitlab::Redis::SharedState.with { |redis| cache_keys.each { |key| redis.expire(key, 60) } }

          skip_and_record(:release, release)

          ttls = Gitlab::Redis::SharedState.with { |redis| cache_keys.map { |key| redis.ttl(key) } }

          expect(ttls).to contain_exactly(be_between(1, 60))
        end

        it 'caches a failure the query finds' do
          skip_and_record(:release, release)
          clear_cache

          expect do
            expect(failure_checks { skip_and_record(:release, release) }).not_to be_empty
          end.not_to change { import_failures.count }
          expect(failure_checks { skip_and_record(:release, release) }).to be_empty
        end

        it 'records the object again when the cached result expired and the failure is gone' do
          skip_and_record(:release, release)
          clear_cache
          import_failures.delete_all

          expect { skip_and_record(:release, release) }.to change { import_failures.count }.by(1)
        end

        it 'caches nothing when the failure is not saved' do
          allow(Gitlab::Import::ImportFailureService).to receive(:track).and_return(ImportFailure.new)

          skip_and_record(:release, release)

          expect(cache_keys).to be_empty
        end
      end

      it 'records only the error class when the error is not a validation error' do
        error = ActiveRecord::RecordNotSaved.new('Failed to save the record', Release.new)

        skipper.execute(kind: :release, provider_object: { id: 601, tag_name: 'v1.0' }) { raise error }

        expect(import_failures.last.exception_message)
          .to eq('GitLab could not save the GitHub object (ActiveRecord::RecordNotSaved)')
      end

      it 'leaves out an identifier the comment URL does not give' do
        failure = skip_and_record(:issue_comment, { id: 303, html_url: nil })

        expect(failure.external_identifiers).to eq('object_type' => 'note', 'note_id' => 303,
          'noteable_type' => 'Issue')
      end

      it 'records only the object type of a kind the GitHub failures list has no identifiers for' do
        failure = skip_and_record(:milestone, { id: 701 })

        expect(failure.external_identifiers).to eq('object_type' => 'milestone')
      end
    end

    context 'with the record the object is applied to' do
      where(:record_class) { [[Issue], [MergeRequest], [Note], [DiffNote], [Release]] }

      with_them do
        it 'skips its validation error' do
          expect(skip_object { raise ActiveRecord::RecordInvalid, record_class.new }).to be_nil
          expect(skipped_count(:release)).to eq(1)
        end
      end
    end

    it 'skips a record not saved error of the object without logging the error message' do
      error = ActiveRecord::RecordNotSaved.new('Failed to save the record', Release.new)

      expect(Gitlab::GithubImport::Logger).to receive(:warn).with(
        hash_including(Labkit::Fields::ERROR_TYPE => 'ActiveRecord::RecordNotSaved')
      ) { |payload| expect(payload).not_to include(:errors) }

      expect(skip_object { raise error }).to be_nil
      expect(skipped_count(:release)).to eq(1)
    end
  end

  context 'when the error does not come from the object itself' do
    context 'with a record the object is not applied to' do
      where(:record_class) do
        [[Import::Sync::ExternalObject], [Import::SourceUser], [User], [Label], [Approval]]
      end

      with_them do
        it 're-raises its validation error and neither counts nor records it' do
          expect { skip_object { raise ActiveRecord::RecordInvalid, record_class.new } }
            .to raise_error(ActiveRecord::RecordInvalid)
          expect(skipped_counter.values).to be_empty
          expect(import_failures).to be_empty
        end
      end
    end

    it 're-raises a record not saved error of the sync mapping' do
      error = ActiveRecord::RecordNotSaved.new('Failed to save the record', Import::Sync::ExternalObject.new)

      expect { skip_object { raise error } }.to raise_error(ActiveRecord::RecordNotSaved)
    end

    it 're-raises a record not saved error that names no record' do
      expect { skip_object { raise ActiveRecord::RecordNotSaved, 'Failed to save the record' } }
        .to raise_error(ActiveRecord::RecordNotSaved)
    end

    it 're-raises a value too long error from the database and neither counts nor records it' do
      user = create(:user)

      # The savepoint keeps the test transaction usable for the queries below.
      expect do
        User.transaction(requires_new: true) { skip_object { user.update_column(:first_name, 'a' * 256) } }
      end.to raise_error(ActiveRecord::ValueTooLong)
      expect(skipped_counter.values).to be_empty
      expect(import_failures).to be_empty
    end

    where(:error) do
      [
        [ActiveRecord::ValueTooLong.new('value too long', sql: 'UPDATE "users" SET "first_name" = $1')],
        [Import::Sync::Errors::MappingConflictError.new('conflict')],
        [Import::Sync::Errors::ProviderObjectError.new('invalid identity')],
        [Import::Sync::Errors::StaleApplicationError.new('stale')],
        [Gitlab::GithubImport::RateLimitError.new('rate limited')],
        [Octokit::NotFound.new],
        [ActiveRecord::StatementInvalid.new('boom')]
      ]
    end

    with_them do
      it 're-raises it and neither counts nor records it' do
        expect { skip_object { raise error } }.to raise_error(error.class)
        expect(skipped_counter.values).to be_empty
        expect(import_failures).to be_empty
      end
    end
  end
end
