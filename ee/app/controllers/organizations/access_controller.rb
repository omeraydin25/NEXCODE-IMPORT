# frozen_string_literal: true

module Organizations
  class AccessController < ApplicationController
    include Gitlab::InternalEventsTracking

    feature_category :organization
    urgency :low

    before_action :check_feature_enabled
    before_action :authorize_organization_access!

    helper_method :can_invite_artifact_registry_members?

    def index
      track_visit('index')
    end

    def artifact_registry
      track_visit('artifact_registry')
    end

    private

    def track_visit(page)
      track_internal_event(
        'visit_organization_access_page',
        user: current_user,
        additional_properties: { label: page }
      )
    end

    def authorize_organization_access!
      access_denied! unless ::ArtifactRegistry::AccessManagerCheckService
        .can_view_organization_access?(current_user: current_user, organization: organization)
    end

    # @note The invite modal searches through the organization admin area until
    #   https://gitlab.com/gitlab-org/gitlab/-/work_items/629712, so only users who can open it can invite.
    def can_invite_artifact_registry_members?
      ::Organizations::Release.enabled?(:org_admin_area, organization) &&
        Ability.allowed?(current_user, :access_organization_admin_area, organization) &&
        ::ArtifactRegistry::AccessManagerCheckService
          .cached_execute(current_user: current_user, organization: organization)
    end
    strong_memoize_attr :can_invite_artifact_registry_members?

    def check_feature_enabled
      render_404 unless Feature.enabled?(:organization_access_ui, current_user)
    end
  end
end
