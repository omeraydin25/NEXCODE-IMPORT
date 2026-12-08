# frozen_string_literal: true

module Govern
  module PoliciesHelper
    # Caps the policy author's own text before it goes into a flash: `actions` has
    # no JSON schema or size limit yet (see Govern::Policy), so the message is
    # unbounded author-controlled input stored in the session.
    AUTHORED_MESSAGE_LIMIT = 500

    # The message a user sees when a settings policy refuses their change. It
    # names the enforcing policy and links to it, so the reason for the failed
    # save is one click away instead of a guess.
    #
    # `settings` is an array of setting names. `authored_message` is the policy
    # author's own block message alone, not a message that already carries the
    # attribution, which would print the policy name twice.
    def govern_settings_locked_message(policy, settings, authored_message: nil)
      govern_attributed_settings_message(
        ::Govern::PolicyEngine::SettingsChangeGate.locked_attribution_template(settings.size),
        policy, settings, authored_message)
    end

    def govern_settings_warning_message(policy, settings, authored_message: nil, would_block: false)
      govern_attributed_settings_message(
        ::Govern::PolicyEngine::SettingsChangeGate.warning_attribution_template(settings.size,
          would_block: would_block),
        policy, settings, authored_message)
    end

    def govern_settings_warnings_flash(warnings)
      sentences = warnings.map do |warning|
        govern_settings_warning_message(
          warning[:policy],
          warning[:settings],
          authored_message: warning[:authored_message],
          would_block: warning[:would_block])
      end

      safe_join(sentences, ' ')
    end

    # Returns nil when the user cannot read the policy, so the name renders
    # unlinked rather than as a link into a 404.
    def govern_policy_store_path_for(policy)
      scope = govern_policy_scope(policy)
      return unless can?(current_user, :read_govern_policy, scope)

      if scope.is_a?(::Group)
        group_security_policy_store_path(scope, policy.id)
      else
        security_policy_store_policy_organization_path(scope, policy.id)
      end
    end

    private

    def govern_attributed_settings_message(template, policy, settings, authored_message)
      attribution = safe_format(template, govern_policy_link_tags(policy),
        settings: settings.to_sentence, policy_name: policy.name)

      # The attribution leads so every message starts with the same sentence
      # naming the policy; the author's own block message follows it rather
      # than replacing it.
      return attribution if authored_message.blank?

      safe_join([attribution, authored_message.to_s.truncate(AUTHORED_MESSAGE_LIMIT)], ' ')
    end

    # A policy is owned by a group, or by its organization when it has no
    # namespace. There is no project-level policy store, so a refusal raised on
    # a project page always links up to the owner.
    def govern_policy_scope(policy)
      group = ::Group.find_by_id(policy.namespace_id) if policy.namespace_id
      return group if group

      ::Organizations::Organization.find_by_id(policy.organization_id)
    end

    def govern_policy_link_tags(policy)
      path = govern_policy_store_path_for(policy)
      return { link_start: '', link_end: '' } unless path

      tag_pair(link_to('', path), :link_start, :link_end)
    end
  end
end
