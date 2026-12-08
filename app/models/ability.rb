# frozen_string_literal: true

class Ability
  COMPOSITE_IDENTITY_DEBUG_BANNER = '######## Ability composite identity check ########'
  COMPOSITE_IDENTITY_DEBUG_FOOTER = '######## end Ability composite identity check ########'

  class << self
    # Given a list of users and a project this method returns the users that can
    # read the given project.
    def users_that_can_read_project(users, project)
      preload_max_access_levels(users, project)

      DeclarativePolicy.subject_scope do
        users.select { |u| allowed?(u, :read_project, project) }
      end
    end

    # Given a list of users and a group this method returns the users that can
    # read the given group.
    def users_that_can_read_group(users, group)
      DeclarativePolicy.subject_scope do
        users.select { |u| allowed?(u, :read_group, group) }
      end
    end

    # Given a list of users and a snippet this method returns the users that can
    # read the given snippet.
    def users_that_can_read_personal_snippet(users, snippet)
      DeclarativePolicy.subject_scope do
        users.select { |u| allowed?(u, :read_snippet, snippet) }
      end
    end

    # A list of users that can read confidential notes in a project
    def users_that_can_read_internal_notes(users, note_parent)
      preload_max_access_levels(users, note_parent)

      DeclarativePolicy.subject_scope do
        users.select { |u| allowed?(u, :read_internal_note, note_parent) }
      end
    end

    def users_that_can_read_confidential_issues(users, container)
      preload_max_access_levels(users, container)

      DeclarativePolicy.subject_scope do
        users.select { |u| allowed?(u, :read_confidential_issues, container) }
      end
    end

    # Returns an Array of Issues that can be read by the given user.
    #
    # issues - The issues to reduce down to those readable by the user.
    # user - The User for which to check the issues
    # filters - A hash of abilities and filters to apply if the user lacks this
    #           ability
    def issues_readable_by_user(issues, user = nil, filters: {})
      issues = apply_filters_if_needed(issues, user, filters)

      filter_allowed(user, :read_issue, issues)
    end
    alias_method :work_items_readable_by_user, :issues_readable_by_user

    # Returns the subjects the user has the given ability on. All subjects must
    # be the same type, so their policy can preload what its conditions read in
    # one go. See BasePolicy.preload_for_batch_checks.
    def filter_allowed(user, ability, subjects)
      subjects = subjects.to_a
      return [] if subjects.empty?

      preload_for_batch_checks(user, subjects)

      DeclarativePolicy.user_scope do
        subjects.select { |subject| allowed?(user, ability, subject) }
      end
    end

    # Preloads what the policy's conditions read for a list of subjects of the same type, for callers that
    # check each subject themselves, such as GraphQL connections authorizing their nodes.
    def preload_for_batch_checks(user, subjects)
      # One subject has nothing to batch, and the preload loads more than a single check reads.
      return unless subjects.many?

      ::Gitlab::Instrumentation::Authz.measure do
        DeclarativePolicy.class_for(subjects.first).preload_for_batch_checks(subjects, user)
      end
    end

    # Returns an Array of MergeRequests that can be read by the given user.
    #
    # merge_requests - MRs out of which to collect MRs readable by the user.
    # user - The User for which to check the merge_requests
    # filters - A hash of abilities and filters to apply if the user lacks this
    #           ability
    def merge_requests_readable_by_user(merge_requests, user = nil, filters: {})
      merge_requests = apply_filters_if_needed(merge_requests, user, filters)

      DeclarativePolicy.user_scope do
        merge_requests.select { |mr| allowed?(user, :read_merge_request, mr) }
      end
    end

    # Returns an Array of Ci::Pipelines that can be read by the given user.
    #
    # pipelines - The pipelines to reduce down to those readable by the user.
    # user - The User for which to check the pipelines
    def pipelines_readable_by_user(pipelines, user = nil)
      DeclarativePolicy.user_scope do
        pipelines.select { |pipeline| allowed?(user, :read_pipeline, pipeline) }
      end
    end

    def feature_flags_readable_by_user(feature_flags, user = nil, filters: {})
      feature_flags = apply_filters_if_needed(feature_flags, user, filters)

      DeclarativePolicy.user_scope do
        feature_flags.select { |flag| allowed?(user, :read_feature_flag, flag) }
      end
    end

    def allowed?(user, ability, subject = :global, **opts)
      ::Gitlab::Instrumentation::Authz.measure { check_allowed?(user, ability, subject, **opts) }
    end

    # Hook call right before ability check.
    def before_check(policy, ability, user, subject, opts)
      # See Support::AbilityCheck and Support::PermissionsCheck.
    end

    # We cache in the request store by default. This can lead to unexpected
    # results if abilities are re-checked after objects are modified and the
    # check depends on the modified attributes. In such cases, you should pass
    # `cache: false` for the second check to ensure all rules get re-evaluated.
    def policy_for(user, subject = :global, cache: true)
      policy_cache = cache ? ::Gitlab::SafeRequestStore.storage : {}

      DeclarativePolicy.policy_for(user, subject, cache: policy_cache)
    end

    # @note The composite identity check runs outside DeclarativePolicy, so it is traced
    #   in its own section after the policy trace.
    # @param user [User, nil]
    # @param ability [Symbol]
    # @param subject [Object, Symbol] the policy subject, or `:global`
    # @param out [#<<] where to write the trace
    # @param opts [Hash] the `allowed?` options; `cache` defaults to `false` here
    # @return [Boolean] what `allowed?` would return
    def debug(user, ability, subject = :global, out: $stderr, **opts)
      if subject.is_a?(Hash)
        opts = subject
        subject = :global
      end

      context = DebugContext.current
      out << context.banner if context

      result = debug_policy(user, ability, subject, out, **opts)

      return result if opts[:composite_identity_check] == false

      composite_result = debug_composite_identity_check(user, ability, subject, result, out, **opts)

      result && composite_result
    end

    # @note Only available in a Rails console. Contexts cannot be nested.
    # @param opts [Hash] options for {Ability::DebugContext.run}
    # @return [Object] the value of the block
    def debug_context(**opts, &block)
      DebugContext.run(**opts, &block)
    end

    # This method is something of a band-aid over the problem. The problem is
    # that some conditions may not be re-entrant, if facts change.
    # (`BasePolicy#admin?` is a known offender, due to the effects of
    # `admin_mode`)
    #
    # To deal with this we need to clear two elements of state: the offending
    # conditions (selected by 'pattern') and the cached ability checks that
    # used them, including abilities checked by other abilities through `can?`.
    #
    # `DeclarativePolicy.invalidate` does both. It deletes the conditions and
    # discards the result of every cached ability check that read them. This
    # relies on the pattern not being _under_-selective.
    def forgetting(pattern, &block)
      keys_before = ::Gitlab::SafeRequestStore.storage.keys

      yield
    ensure
      forget_all_but(keys_before, matching: pattern)
    end

    private

    def check_allowed?(user, ability, subject = :global, **opts)
      if subject.is_a?(Hash)
        opts = subject
        subject = :global
      end

      policy = policy_for(user, subject, cache: opts.fetch(:cache, true))

      before_check(policy, ability.to_sym, user, subject, opts)

      result = with_policy_scope(opts[:scope]) { policy.allowed?(ability) }

      return result unless composite_identity_check_required?(user, opts)

      result && with_composite_identity_check(user, ability, subject, **opts)
    end

    # Project abilities resolve membership through ProjectTeam#max_member_access_for_user, which
    # reads from a request-scoped store. Filling that store up front collapses the per-user lookups
    # into one query, and skips users already cached so repeated bulk checks add no queries.
    def preload_max_access_levels(users, container)
      return unless container.is_a?(Project)

      container.team.max_member_access_for_user_ids(users.map(&:id))
    end

    def forget_all_but(keys_before, matching:)
      storage = ::Gitlab::SafeRequestStore.storage
      added_keys = storage.keys - keys_before

      forgotten_keys = added_keys.select do |key|
        key.is_a?(String) && key.start_with?('/dp') && key =~ matching
      end

      DeclarativePolicy.invalidate(storage, forgotten_keys)
    end

    def apply_filters_if_needed(elements, user, filters)
      filters.each do |ability, filter|
        elements = filter.call(elements) unless allowed?(user, ability)
      end

      elements
    end

    def with_composite_identity_check(user, ability, subject = :global, **opts)
      check_user = find_user_for_composite_identity_check(user)

      return false if check_user.nil?

      allowed?(
        check_user,
        ability,
        subject,
        **opts.merge(composite_identity_check: false)
      )
    end

    def with_policy_scope(scope, &block)
      case scope
      when :user
        DeclarativePolicy.user_scope(&block)
      when :subject
        DeclarativePolicy.subject_scope(&block)
      else
        yield
      end
    end

    def composite_identity_check_required?(user, opts)
      opts[:composite_identity_check] != false &&
        user.respond_to?(:composite_identity_enforced?) &&
        user.composite_identity_enforced?
    end

    def debug_policy(user, ability, subject, out, **opts)
      context = DebugContext.current
      context&.apply(user)

      policy = policy_for(user, subject, cache: opts.fetch(:cache, false))

      out << "DeclarativePolicy: #{ability} (#{debug_label(user)} : #{debug_label(subject)})\n"

      result = with_policy_scope(opts[:scope]) do
        policy.debug(ability.to_sym, out)
        policy.allowed?(ability)
      end

      out << "=> #{result ? 'allowed' : 'denied'}\n"
      result
    end

    def debug_composite_identity_check(user, ability, subject, policy_result, out, **opts)
      out << "\n#{COMPOSITE_IDENTITY_DEBUG_BANNER}\n"

      result = if composite_identity_check_required?(user, opts)
                 debug_line(out, nil, 'note', 'policy denied: allowed? stops before this check') unless policy_result
                 debug_line(out, true, 'enforced', "composite_identity_enforced? (#{debug_label(user)})")
                 debug_composite_identity_policy(user, ability, subject, out, **opts)
               else
                 debug_line(out, nil, 'skipped', composite_identity_skip_reason(user))
                 true
               end

      out << "#{COMPOSITE_IDENTITY_DEBUG_FOOTER}\n"
      result
    end

    def debug_composite_identity_policy(user, ability, subject, out, **opts)
      unless ::Gitlab::SafeRequestStore.active?
        debug_line(out, false, 'error',
          'RequestStore is not active: composite identity links are not kept. Wrap the call in Ability.debug_context')
        return false
      end

      check_user = debug_composite_identity_user(user, out)
      result = check_user.present? &&
        debug_policy(check_user, ability, subject, out, **opts.merge(composite_identity_check: false))

      debug_line(out, result, 'result', "composite identity check #{result ? 'passed' : 'failed'}")
      result
    end

    # @note The user comes from `find_user_for_composite_identity_check`, as in
    #   `with_composite_identity_check`, so the trace cannot disagree with `allowed?`.
    # @param user [User]
    # @param out [#<<]
    # @return [User, nil] the user to check as
    def debug_composite_identity_user(user, out)
      if user.service_account?
        identity = ::Gitlab::Auth::Identity.fabricate(user)

        debug_line(out, nil, 'identity', "#{debug_label(user)} is a service account: finding its scoped user")
        debug_line(out, identity.linked?, 'linked', 'identity link found in the request store')
        debug_line(out, identity.valid?, 'valid', 'linked, and the scoped user is not itself composite')
      else
        debug_line(out, nil, 'identity', "#{debug_label(user)} is not a service account: finding its primary user")
      end

      check_user = find_user_for_composite_identity_check(user)
      resolved = check_user ? "checking as #{debug_label(check_user)}" : 'no user to check as'

      debug_line(out, check_user.present?, 'resolved', resolved)
      check_user
    end

    def composite_identity_skip_reason(user)
      unless user.respond_to?(:composite_identity_enforced?)
        return "#{debug_label(user)} does not support composite identity"
      end

      "composite_identity_enforced? is false for #{debug_label(user)}"
    end

    def debug_line(out, passed, tag, text)
      symbol = case passed
               when true then '+'
               when false then '-'
               else ' '
               end

      out << "#{symbol} {#{tag}} #{text}\n"
    end

    def debug_label(object)
      case object
      when nil then 'anonymous'
      when ::User then "@#{object.username}"
      when Symbol then object.inspect
      else "#{object.class.name}/#{object.try(:id)}"
      end
    end

    def find_user_for_composite_identity_check(user)
      return Gitlab::Auth::Identity.find_primary_user_by_scoped_user_id(user.id) unless user.service_account?

      identity = ::Gitlab::Auth::Identity.fabricate(user)
      return unless identity&.valid?

      identity.scoped_user
    end
  end
end

Ability.prepend_mod_with('AbilityPrepend')
