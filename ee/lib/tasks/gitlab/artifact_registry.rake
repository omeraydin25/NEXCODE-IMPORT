# frozen_string_literal: true

# Corrects the billing anchor Artifact Registry stores for one organization's
# namespace, setting it to the organization's only top-level group on
# GitLab.com and to the instance placeholder elsewhere.
#
# @param organization_id - ID of the organization whose namespace is re-anchored
# @param admin_user_id - ID of the administrator Artifact Registry records as the actor
#
# @example
#   bundle exec rake "gitlab:artifact_registry:reanchor_billing_anchor[1,1]"

namespace :gitlab do
  namespace :artifact_registry do
    desc "GitLab | Artifact Registry | Correct the billing anchor of an organization's namespace"
    task :reanchor_billing_anchor, [:organization_id, :admin_user_id] => :gitlab_environment do |_t, args|
      organization_id = args.organization_id.presence
      raise(ArgumentError, 'Organization ID is required') unless organization_id

      organization = Organizations::Organization.find_by_id(organization_id)
      raise(ArgumentError, "Organization #{organization_id} does not exist") unless organization

      admin_user_id = args.admin_user_id.presence
      raise(ArgumentError, 'Administrator user ID is required') unless admin_user_id

      user = User.find_by_id(admin_user_id)
      raise(ArgumentError, "User #{admin_user_id} does not exist") unless user

      administrator = user.can_admin_all_resources?
      raise(ArgumentError, "User #{admin_user_id} is not an administrator") unless administrator

      result = ArtifactRegistry::ReanchorBillingAnchorService.new(
        organization: organization,
        current_user: user,
        service_credential: ArtifactRegistry::ServiceCredential.new
      ).execute

      abort(result.message) if result.error?

      puts result.message
    end
  end
end
