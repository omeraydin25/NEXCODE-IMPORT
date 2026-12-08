# frozen_string_literal: true

module Security
  module ScanResultPolicies
    module BypassContexts
      class AutomaticMergeRequestContext < MergeRequestContext
        def audit_name(_bypass_type)
          'security_policy_merge_request_automatic_bypass'
        end

        def audit_message(project:, user:, security_policy:, bypass_type: nil, **_kwargs)
          actor_description = bot_actor_description(user, bypass_type) || user.name

          <<~MSG.squish
            Security policy #{security_policy.name} in merge request
            (#{project.full_path}!#{merge_request.iid}) has been automatically bypassed by #{actor_description}
          MSG
        end
      end
    end
  end
end
