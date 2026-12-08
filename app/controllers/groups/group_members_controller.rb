# frozen_string_literal: true

class Groups::GroupMembersController < Groups::ApplicationController
  include MembershipActions
  include Members::InviteModalActions
  include MembersPresentation
  include SortingHelper
  include Gitlab::Utils::StrongMemoize

  MEMBER_PER_PAGE_LIMIT = 50

  # Authorize
  before_action :authorize_read_group_member!, only: :index
  before_action :authorize_update_group_member!, only: :update
  before_action :authorize_delete_group_member!, only: :destroy
  before_action :authorize_admin_member_access_request!, only: :approve_access_request
  before_action :authorize_create_group_member!, only: [:resend_invite, :invite_search]
  before_action :check_member_add_update_rate_limit!, only: [:update, :approve_access_request]
  before_action :check_member_notification_email_rate_limit!, only: :resend_invite
  before_action :check_member_delete_rate_limit!, only: :destroy

  skip_before_action :check_two_factor_requirement, only: :leave
  skip_cross_project_access_check :index, :update, :destroy, :request_access,
    :approve_access_request, :leave, :resend_invite, :override

  feature_category :groups_and_projects
  urgency :low

  def index
    @sort = index_params[:sort].presence || sort_value_name
    @include_relations ||= requested_relations(:groups_with_inherited_permissions)

    if can?(current_user, :read_group_member_invite, @group)
      @invited_members = invited_members

      search_invited = index_params[:search_invited]
      @invited_members = search_invited_members(@invited_members, search_invited) if search_invited.present?

      @invited_members = present_invited_members(@invited_members)
    end

    @members = present_group_members(non_invited_members)
    @placeholder_users_count = placeholder_users_count

    @requesters = present_members(
      AccessRequestsFinder.new(@group).execute(current_user)
    )
  end

  # MembershipActions concern
  alias_method :membershipable, :group

  private

  def members
    @members ||= GroupMembersFinder
      .new(@group, current_user, params: filter_params)
      .execute(include_relations: requested_relations)
  end

  def invited_members
    members.invite.with_invited_user_state
  end

  def non_invited_members
    members.non_invite
  end

  def search_invited_members(invited_members, query)
    invited_members.search_by_invite_email_or_user(query)
  end

  def present_invited_members(invited_members)
    present_members(invited_members
      .page(member_page_params[:invited_members_page])
      .per(MEMBER_PER_PAGE_LIMIT))
  end

  def present_group_members(members)
    present_members(members
      .page(member_page_params[:page])
      .per(MEMBER_PER_PAGE_LIMIT))
  end

  def index_params
    params.permit(:sort, :search_invited)
  end
  strong_memoize_attr :index_params

  def member_page_params
    params.permit(:invited_members_page, :page)
  end
  strong_memoize_attr :member_page_params

  def filter_params
    params.permit(:two_factor, :search, :user_type, :max_role).merge(sort: @sort)
  end

  def membershipable_members
    group.members
  end

  def plain_source_type
    'group'
  end

  def source_type
    _("group")
  end

  def source
    group
  end

  def members_page_url
    polymorphic_url([group, :members])
  end

  def root_params_key
    :group_member
  end

  def placeholder_users_count
    {
      pagination: {
        total_items: placeholder_users.count,
        awaiting_reassignment_items: placeholder_users.awaiting_reassignment.count,
        reassigned_items: placeholder_users.reassigned.count
      }
    }
  end

  def placeholder_users
    Import::SourceUsersFinder.new(@group, current_user).execute
  end
  strong_memoize_attr :placeholder_users
end

Groups::GroupMembersController.prepend_mod_with('Groups::GroupMembersController')
