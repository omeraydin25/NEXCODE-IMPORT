# frozen_string_literal: true

module Import
  module Sync
    module Repositories
      module WorkItems
        # Lets a pass go on past one GitHub object that GitLab rejects, such as a release name over 255 characters.
        # A retry would fail on the same object, so it is logged, counted and recorded as an import failure, as the
        # initial import does, instead of failing the pass.
        # The mapping version is never written for a skipped object, so a later GitHub edit is applied.
        class RejectedObjectSkipper
          # ValueTooLong is not skipped: the object tables have no varchar(n) columns, so it comes from another table.
          REJECTED_ERRORS = [ActiveRecord::RecordInvalid, ActiveRecord::RecordNotSaved].freeze
          # The GitLab records a GitHub object is applied to. Any other record failing is a sync defect.
          OBJECT_RECORD_TYPES = %w[Issue MergeRequest Note Release].freeze

          def initialize(repository)
            @repository = repository
            @project = repository.project
          end

          # @param kind [Symbol] the kind of GitHub object, as in Import::Sync::ExternalObject
          # @param provider_object [Hash] the GitHub object as listed
          # @param merge_request_iid [Integer, nil] the pull request number of a review, which the review lacks
          # @return the block's value, or nil when the object was skipped
          def execute(kind:, provider_object:, merge_request_iid: nil)
            yield
          rescue *REJECTED_ERRORS => error
            raise unless object_rejected?(error)

            log_skipped(kind, provider_object, error)
            count_skipped(kind)
            record_failure(failure_identifiers(kind, provider_object, merge_request_iid), error)

            nil
          end

          private

          attr_reader :repository, :project

          def object_rejected?(error)
            record = error.record
            !record.nil? && OBJECT_RECORD_TYPES.include?(record.class.base_class.name)
          end

          def log_skipped(kind, provider_object, error)
            payload = {
              message: 'skipping GitHub object that GitLab rejected',
              import_sync_repository_id: repository.id,
              Labkit::Fields::GL_PROJECT_ID => project.id,
              Labkit::Fields::ERROR_TYPE => error.class.name,
              kind: kind,
              errors: validation_errors(error)
            }

            ::Gitlab::GithubImport::Logger.warn(**payload.merge(identifier(kind, provider_object)).compact)
          end

          # @note The issues list gives a pull request's issue id, which is not the id its mapping uses.
          def identifier(kind, provider_object)
            return { provider_number: provider_object[:number] } if kind == :pull_request

            { provider_object_xid: provider_object[:id] }
          end

          # @note Only validation messages are logged: other errors can carry the rejected content.
          def validation_errors(error)
            return unless error.is_a?(ActiveRecord::RecordInvalid) && error.record

            error.record.errors.full_messages
          end

          def count_skipped(kind)
            ::Gitlab::Metrics.counter(
              :gitlab_import_sync_skipped_objects_total,
              'Number of times GitHub continuous sync skipped a GitHub object because GitLab rejected it'
            ).increment(kind: kind)
          end

          # @note A rejected release is listed again on every pass, so an object already recorded is not recorded again.
          def record_failure(identifiers, error)
            cache_key = failure_cache_key(identifiers)
            return if failure_recorded?(identifiers, cache_key)

            failure = ::Gitlab::Import::ImportFailureService.track(
              project_id: project.id,
              exception: Errors::RejectedObjectError.new(failure_message(error)),
              error_source: self.class.name,
              fail_import: false,
              capture_exception: false,
              external_identifiers: identifiers
            )

            cache_failure_recorded(cache_key) if failure.persisted?
          end

          # @note Only a recorded failure is cached, without refreshing its TTL, so a failure that is gone is
          #   found missing within a day.
          def failure_recorded?(identifiers, cache_key)
            return true if ::Gitlab::Cache::Import::Caching.read(cache_key, refresh: false).present?

            recorded = project.import_failures
              .with_source_and_external_identifiers(self.class.name, identifiers).exists?
            cache_failure_recorded(cache_key) if recorded

            recorded
          end

          def cache_failure_recorded(cache_key)
            ::Gitlab::Cache::Import::Caching.write(cache_key, 1)
          end

          # @note Keyed by project, as the import failures are, so the cache cannot disagree with the query.
          def failure_cache_key(identifiers)
            digest = OpenSSL::Digest::SHA256.hexdigest(::Gitlab::Json.dump(identifiers))

            "github-import/sync/projects/#{project.id}/rejected-object-failures/#{digest}"
          end

          def failure_message(error)
            messages = validation_errors(error)
            return "Validation failed: #{messages.join(', ')}" if messages.present?

            "GitLab could not save the GitHub object (#{error.class.name})"
          end

          # @note The keys and object types are the ones Import::GithubFailureEntity reads for the initial import, so
          #   the failure is listed with its title and GitHub link.
          def failure_identifiers(kind, provider_object, merge_request_iid)
            identifiers =
              case kind
              when :issue, :pull_request
                { object_type: kind.to_s, iid: provider_object[:number], title: provider_object[:title] }
              when :issue_comment then note_identifiers(provider_object)
              when :review_comment then diff_note_identifiers(provider_object)
              when :review
                { object_type: 'pull_request_review', review_id: provider_object[:id],
                  merge_request_iid: merge_request_iid }
              when :release then { object_type: 'release', tag: provider_object[:tag_name] }
              else { object_type: kind.to_s }
              end

            identifiers.compact
          end

          def note_identifiers(provider_comment)
            noteable = provider_comment[:html_url].to_s
              .match(::Gitlab::GithubImport::Representation::Note::NOTEABLE_TYPE_REGEX)

            {
              object_type: 'note',
              note_id: provider_comment[:id],
              noteable_type: noteable && noteable[:type] == 'pull' ? 'MergeRequest' : 'Issue',
              noteable_iid: noteable && noteable[:iid].to_i
            }
          end

          def diff_note_identifiers(provider_comment)
            noteable = provider_comment[:html_url].to_s
              .match(::Gitlab::GithubImport::Representation::DiffNote::NOTEABLE_ID_REGEX)

            { object_type: 'diff_note', note_id: provider_comment[:id], noteable_iid: noteable && noteable[:iid].to_i }
          end
        end
      end
    end
  end
end
