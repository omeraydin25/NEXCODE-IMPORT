# frozen_string_literal: true

module ArtifactRegistry
  # Searches the organization's users who hold no direct role on a repository.
  class AssignableUsersService
    # Runs in Puma, and each batch is one IAM call with the page-load deadline.
    MAX_BATCHES = 5
    MAX_RUNTIME = 10.seconds
    BATCH_STATEMENT_TIMEOUT_MS = 4500

    # @param after_user_id [Integer] the user id to resume after, 0 for the first page
    # @param page_size [Integer] also the size of a batch, fewer than LookupRoleAssignmentsService::MAX_PAGE_SIZE
    def initialize(current_user:, organization:, repository_id:, search:, page_size:, after_user_id: 0)
      @current_user = current_user
      @organization = organization
      @repository_id = repository_id
      @search = search
      unless page_size.between?(1, LookupRoleAssignmentsService::MAX_PAGE_SIZE - 1)
        raise ArgumentError, 'page_size is out of range'
      end

      @page_size = page_size
      @after_user_id = after_user_id
    end

    # @return [ServiceResponse] the payload holds the page as organization_users and next_cursor_id,
    #   the user id to resume after, nil when no match is left
    def execute
      caller_or_input_error = lookup.preflight_error
      return caller_or_input_error if caller_or_input_error

      limiter = Gitlab::Metrics::RuntimeLimiter.new(MAX_RUNTIME)
      page = []
      last_scanned_id = after_user_id

      MAX_BATCHES.times do |batch|
        candidates = candidates_after(last_scanned_id)
        unless candidates
          return search_timeout_error if batch == 0

          break
        end

        result = lookup.execute(subjects: candidates.map(&:user_id))
        return result if result.error?

        assignable = without_assigned(candidates, result.payload[:role_assignments])
        taken = assignable.first(page_size - page.size)
        page.concat(taken)

        return success(page, nil) if candidates.size < page_size && taken.size == assignable.size
        return success(page, page.last.user_id) if page.size == page_size

        last_scanned_id = candidates.last.user_id
        break if limiter.over_time?
      end

      success(page, last_scanned_id)
    end

    private

    attr_reader :current_user, :organization, :repository_id, :search, :page_size, :after_user_id

    def candidates_after(cursor_user_id)
      ApplicationRecord.with_fast_read_statement_timeout(BATCH_STATEMENT_TIMEOUT_MS) do # rubocop:disable Performance/ActiveRecordSubtransactionMethods -- called outside a transaction
        ::Organizations::OrganizationUsersFinder
          .new(organization: organization, current_user: current_user, search: search)
          .execute
          .user_id_after(cursor_user_id)
          .keyset_order_by_user_id(organization, :asc)
          .limit(page_size)
          .to_a
      end
    rescue ActiveRecord::QueryCanceled => e # rubocop:disable Database/RescueQueryCanceled -- a slow search ends the scan instead of failing the request
      Gitlab::ErrorTracking.log_exception(e)
      nil
    end

    def search_timeout_error
      ServiceResponse.error(
        message: s_('ArtifactRegistry|The user search took too long. Try a more specific search term.'),
        reason: :search_too_broad
      )
    end

    def without_assigned(candidates, role_assignments)
      assigned_user_ids = role_assignments.to_set { |assignment| assignment.subject.identity.local_id.to_i }

      candidates.reject { |candidate| assigned_user_ids.include?(candidate.user_id) }
    end

    def lookup
      @lookup ||= LookupRoleAssignmentsService.new(
        current_user: current_user,
        organization: organization,
        resource_ids: [repository_id],
        timeout: BaseService::READ_TIMEOUT_SECONDS
      )
    end

    def success(page, next_cursor_id)
      ServiceResponse.success(payload: { organization_users: page, next_cursor_id: next_cursor_id })
    end
  end
end
