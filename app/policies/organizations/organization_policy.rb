# frozen_string_literal: true

module Organizations
  class OrganizationPolicy < BasePolicy
    condition(:organization_user) { Organizations::OrganizationUser.member?(@subject, @user) }

    desc "User owns the organization"
    condition(:organization_owner) { user_is_organization_admin?(@subject) }

    desc 'Organization is public'
    condition(:public_organization, scope: :subject, score: 0) { @subject.public? }

    desc "Organization is the default"
    condition(:default_organization, scope: :subject, score: 0) { @subject.default? }

    condition(:members_read_users_enabled, scope: :subject) do
      Feature.enabled?(:organization_members_read_users, @subject)
    end

    rule { public_organization }.policy do
      enable :read_organization
      enable :read_work_item_type
    end

    rule { admin }.policy do
      enable(*Authz::Role.get(:admin).permissions(:organization))
    end

    rule { organization_owner }.policy do
      enable(*Authz::Role.get(:organization_owner).permissions(:organization))
    end

    rule { default_organization }.prevent :delete_organization

    rule { blocked | deactivated | inactive }.policy do
      prevent :delete_organization
      prevent :restore_organization
    end

    rule { organization_user }.policy do
      enable(*Authz::Role.get(:organization_user).permissions(:organization))
    end

    rule { ~members_read_users_enabled & ~organization_owner & ~admin }.prevent :read_organization_user
  end
end

Organizations::OrganizationPolicy.prepend_mod_with('Organizations::OrganizationPolicy')
