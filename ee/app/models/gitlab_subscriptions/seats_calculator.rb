# frozen_string_literal: true

module GitlabSubscriptions
  # This class is being validated against the production billable member queries in
  # https://gitlab.com/gitlab-org/gitlab/-/work_items/636904. Its results are not
  # intended to be used for seat counts elsewhere until this validation is complete.
  class SeatsCalculator
    class << self
      def execute(hierarchy_root)
        {
          direct_memberships: direct_membership_seats(hierarchy_root),
          project_group_links: project_group_link_seats(hierarchy_root),
          group_group_links: group_group_link_seats(hierarchy_root)
        }
      end

      private

      def direct_membership_seats(hierarchy_root)
        click_house_execute(hierarchy_root, direct_memberships_query(hierarchy_root))
      end

      def project_group_link_seats(hierarchy_root)
        placeholders = { guest: ::Gitlab::Access::GUEST }

        click_house_execute(hierarchy_root, project_group_links_query(hierarchy_root), placeholders)
      end

      def group_group_link_seats(hierarchy_root)
        placeholders = { guest: ::Gitlab::Access::GUEST }

        click_house_execute(hierarchy_root, group_group_links_query(hierarchy_root), placeholders)
      end

      def click_house_execute(hierarchy_root, raw_query, placeholders = {})
        query = ::ClickHouse::Client::Query.new(
          raw_query: raw_query,
          placeholders: {
            traversal_path: hierarchy_root.traversal_path(with_organization: true),
            planner: ::Gitlab::Access::PLANNER,
            minimal_access: ::Gitlab::Access::MINIMAL_ACCESS,
            user_types: User.user_types.except(*HasUserType::BOT_USER_TYPES).values,
            user_state: User.state_machines[:state].states[:active].value,
            member_state: Member.state_machines[:state].states[:active].value,
            base_seat: GitlabSubscriptions::SeatAssignment.seat_types[:base],
            planner_seat: GitlabSubscriptions::SeatAssignment.seat_types[:plan],
            free_seat: GitlabSubscriptions::SeatAssignment.seat_types[:free]
          }.merge(placeholders)
        )

        result = ::Gitlab::ApplicationContext.with_context(**context(hierarchy_root)) do
          ::ClickHouse::Client.select(query, :main)
        end

        result.first.transform_keys(&:to_sym).transform_values { |user_ids| user_ids.map(&:to_i) }
      end

      def context(hierarchy_root)
        key = hierarchy_root.is_a?(Organizations::Organization) ? :organization : :namespace

        { :feature_category => 'seat_cost_management', key => hierarchy_root }
      end

      def direct_memberships_query(hierarchy_root)
        <<~CH
          WITH members AS (
            SELECT
              traversal_path,
              id,
              toInt64(splitByChar('/', traversal_path)[2]) AS root_namespace_id,
              argMax(user_id, _siphon_replicated_at) AS user_id,
              argMax(access_level, _siphon_replicated_at) AS access_level,
              argMax(tuple(member_role_id), _siphon_replicated_at).1 AS member_role_id,
              argMax(state, _siphon_replicated_at) AS state,
              argMax(tuple(requested_at), _siphon_replicated_at).1 AS requested_at,
              argMax(tuple(invite_token), _siphon_replicated_at).1 AS invite_token,
              argMax(_siphon_deleted, _siphon_replicated_at) AS _siphon_deleted
            FROM siphon_members
            WHERE startsWith(traversal_path, {traversal_path:String})
            GROUP BY traversal_path, id
            HAVING _siphon_deleted = false
          ),
          namespace_bans AS (
            SELECT
              traversal_path,
              id,
              argMax(namespace_id, _siphon_replicated_at) AS root_namespace_id,
              argMax(user_id, _siphon_replicated_at) AS user_id,
              argMax(_siphon_deleted, _siphon_replicated_at) AS _siphon_deleted
            FROM
              siphon_namespace_bans
            WHERE startsWith(traversal_path, {traversal_path:String})
            GROUP BY traversal_path, id
            HAVING _siphon_deleted = false
          ),
          member_roles AS (
            SELECT
              traversal_path,
              id,
              argMax(occupies_seat, _siphon_replicated_at) AS occupies_seat,
              argMax(base_access_level, _siphon_replicated_at) AS base_access_level,
              argMax(_siphon_deleted, _siphon_replicated_at) AS _siphon_deleted
            FROM siphon_member_roles
            WHERE startsWith(traversal_path, {traversal_path:String})
            GROUP BY traversal_path, id
            HAVING _siphon_deleted = false
          ),
          user_highest_role AS (
            SELECT
              user_id,
              max(access_level) AS access_level
            FROM members
            WHERE state = {member_state:Int8}
            AND requested_at IS NULL
            AND invite_token IS NULL
            AND (user_id, root_namespace_id) NOT IN (SELECT user_id, root_namespace_id FROM namespace_bans)
            GROUP BY user_id
          ),
          users_with_custom_billable_seat AS (
            SELECT
              user_id
            FROM members
            WHERE state = {member_state:Int8}
            AND requested_at IS NULL
            AND invite_token IS NULL
            AND (user_id, root_namespace_id) NOT IN (SELECT user_id, root_namespace_id FROM namespace_bans)
            AND member_role_id IN (SELECT id FROM member_roles WHERE occupies_seat = true AND base_access_level > {minimal_access:Int64})
          ),
          users AS (
            SELECT
              id,
              argMax(state, _siphon_replicated_at) AS state,
              argMax(user_type, _siphon_replicated_at) AS user_type,
              argMax(_siphon_deleted, _siphon_replicated_at) AS _siphon_deleted
            FROM siphon_users
            WHERE id IN (SELECT user_id FROM user_highest_role)
            GROUP BY id
            HAVING _siphon_deleted = false
          ),
          user_seats AS (
            SELECT
              u.id AS user_id,
              #{seat_type_clause(hierarchy_root)}
            FROM user_highest_role AS hr
            JOIN users AS u ON hr.user_id = u.id
            WHERE u.state = {user_state:String}
            AND u.user_type IN ({user_types:Array(Int8)})
          )
          SELECT
            groupArrayIf(user_id, seat_type = {base_seat:Int8}) AS base_seat_user_ids,
            groupArrayIf(user_id, seat_type = {planner_seat:Int8}) AS planner_seat_user_ids,
            groupArrayIf(user_id, seat_type = {free_seat:Int8}) AS free_seat_user_ids
          FROM user_seats;
        CH
      end

      def project_group_links_query(hierarchy_root)
        <<~CH
          WITH links AS (
            SELECT
              traversal_path,
              id,
              toInt64(splitByChar('/', traversal_path)[2]) AS project_root_id,
              argMax(group_id, _siphon_replicated_at) AS group_id,
              argMax(group_access, _siphon_replicated_at) AS group_access,
              argMax(_siphon_deleted, _siphon_replicated_at) AS _siphon_deleted
            FROM siphon_project_group_links
            WHERE startsWith(traversal_path, {traversal_path:String})
            GROUP BY traversal_path, id
            HAVING _siphon_deleted = false
          ),
          invited_groups AS (
            SELECT
              id,
              dictGetOrDefault('namespace_traversal_paths_dict', 'traversal_path', id, '0/') AS traversal_path
            FROM (SELECT DISTINCT group_id AS id FROM links)
          ),
          invited_group_paths AS (
            SELECT DISTINCT
              ancestor_path,
              project_root_id,
              group_access
            FROM (
              SELECT
                l.project_root_id AS project_root_id,
                l.group_access AS group_access,
                splitByChar('/', g.traversal_path) AS group_path_parts
              FROM links AS l
              INNER JOIN invited_groups AS g ON g.id = l.group_id
            )
            ARRAY JOIN arrayMap(
              i -> concat(arrayStringConcat(arraySlice(group_path_parts, 1, i), '/'), '/'),
              range(2, length(group_path_parts))
            ) AS ancestor_path
          ),
          members AS (
            SELECT
              traversal_path,
              id,
              argMax(user_id, _siphon_replicated_at) AS user_id,
              argMax(access_level, _siphon_replicated_at) AS access_level,
              argMax(tuple(member_role_id), _siphon_replicated_at).1 AS member_role_id,
              argMax(source_type, _siphon_replicated_at) AS source_type,
              argMax(type, _siphon_replicated_at) AS type,
              argMax(state, _siphon_replicated_at) AS state,
              argMax(tuple(requested_at), _siphon_replicated_at).1 AS requested_at,
              argMax(tuple(invite_token), _siphon_replicated_at).1 AS invite_token,
              argMax(_siphon_deleted, _siphon_replicated_at) AS _siphon_deleted
            FROM siphon_members
            WHERE traversal_path IN (SELECT ancestor_path FROM invited_group_paths)
            GROUP BY traversal_path, id
            HAVING _siphon_deleted = false
          ),
          member_roles AS (
            SELECT
              traversal_path,
              id,
              argMax(occupies_seat, _siphon_replicated_at) AS occupies_seat,
              argMax(_siphon_deleted, _siphon_replicated_at) AS _siphon_deleted
            FROM siphon_member_roles
            WHERE id IN (SELECT member_role_id FROM members)
            GROUP BY traversal_path, id
            HAVING _siphon_deleted = false
          ),
          namespace_bans AS (
            SELECT
              traversal_path,
              id,
              argMax(namespace_id, _siphon_replicated_at) AS root_namespace_id,
              argMax(user_id, _siphon_replicated_at) AS user_id,
              argMax(_siphon_deleted, _siphon_replicated_at) AS _siphon_deleted
            FROM siphon_namespace_bans
            WHERE startsWith(traversal_path, {traversal_path:String})
            GROUP BY traversal_path, id
            HAVING _siphon_deleted = false
          ),
          link_memberships AS (
            SELECT
              m.user_id AS user_id,
              least(m.access_level, p.group_access) AS access_level,
              m.access_level = {guest:Int64}
                AND p.group_access > {guest:Int64}
                AND m.member_role_id IN (SELECT id FROM member_roles WHERE occupies_seat = true) AS custom_billable_seat
            FROM members AS m
            INNER JOIN invited_group_paths AS p ON p.ancestor_path = m.traversal_path
            WHERE m.source_type = 'Namespace'
            AND m.type = 'GroupMember'
            AND m.state = {member_state:Int8}
            AND m.requested_at IS NULL
            AND m.invite_token IS NULL
            AND m.access_level > {minimal_access:Int64}
            AND (m.user_id, p.project_root_id) NOT IN (SELECT user_id, root_namespace_id FROM namespace_bans)
          ),
          user_highest_role AS (
            SELECT
              user_id,
              max(access_level) AS access_level
            FROM link_memberships
            GROUP BY user_id
          ),
          users_with_custom_billable_seat AS (
            SELECT
              user_id
            FROM link_memberships
            WHERE custom_billable_seat
          ),
          users AS (
            SELECT
              id,
              argMax(state, _siphon_replicated_at) AS state,
              argMax(user_type, _siphon_replicated_at) AS user_type,
              argMax(_siphon_deleted, _siphon_replicated_at) AS _siphon_deleted
            FROM siphon_users
            WHERE id IN (SELECT user_id FROM user_highest_role)
            GROUP BY id
            HAVING _siphon_deleted = false
          ),
          user_seats AS (
            SELECT
              u.id AS user_id,
              #{seat_type_clause(hierarchy_root)}
            FROM user_highest_role AS hr
            JOIN users AS u ON hr.user_id = u.id
            WHERE u.state = {user_state:String}
            AND u.user_type IN ({user_types:Array(Int8)})
          )
          SELECT
            groupArrayIf(user_id, seat_type = {base_seat:Int8}) AS base_seat_user_ids,
            groupArrayIf(user_id, seat_type = {planner_seat:Int8}) AS planner_seat_user_ids,
            groupArrayIf(user_id, seat_type = {free_seat:Int8}) AS free_seat_user_ids
          FROM user_seats;
        CH
      end

      def group_group_links_query(hierarchy_root)
        <<~CH
          WITH links AS (
            SELECT
              traversal_path,
              id,
              toInt64(splitByChar('/', traversal_path)[2]) AS shared_root_id,
              argMax(shared_with_group_id, _siphon_replicated_at) AS group_id,
              argMax(group_access, _siphon_replicated_at) AS group_access,
              argMax(tuple(member_role_id), _siphon_replicated_at).1 AS member_role_id,
              argMax(_siphon_deleted, _siphon_replicated_at) AS _siphon_deleted
            FROM siphon_group_group_links
            WHERE startsWith(traversal_path, {traversal_path:String})
            GROUP BY traversal_path, id
            HAVING _siphon_deleted = false
          ),
          invited_groups AS (
            SELECT
              id,
              dictGetOrDefault('namespace_traversal_paths_dict', 'traversal_path', id, '0/') AS traversal_path
            FROM (SELECT DISTINCT group_id AS id FROM links)
          ),
          invited_group_paths AS (
            SELECT DISTINCT
              ancestor_path,
              shared_root_id,
              group_access,
              link_has_custom_role
            FROM (
              SELECT
                l.shared_root_id AS shared_root_id,
                l.group_access AS group_access,
                l.member_role_id IS NOT NULL AS link_has_custom_role,
                splitByChar('/', g.traversal_path) AS group_path_parts
              FROM links AS l
              INNER JOIN invited_groups AS g ON g.id = l.group_id
            )
            ARRAY JOIN arrayMap(
              i -> concat(arrayStringConcat(arraySlice(group_path_parts, 1, i), '/'), '/'),
              range(2, length(group_path_parts))
            ) AS ancestor_path
          ),
          members AS (
            SELECT
              traversal_path,
              id,
              argMax(user_id, _siphon_replicated_at) AS user_id,
              argMax(access_level, _siphon_replicated_at) AS access_level,
              argMax(tuple(member_role_id), _siphon_replicated_at).1 AS member_role_id,
              argMax(source_type, _siphon_replicated_at) AS source_type,
              argMax(type, _siphon_replicated_at) AS type,
              argMax(state, _siphon_replicated_at) AS state,
              argMax(tuple(requested_at), _siphon_replicated_at).1 AS requested_at,
              argMax(tuple(invite_token), _siphon_replicated_at).1 AS invite_token,
              argMax(_siphon_deleted, _siphon_replicated_at) AS _siphon_deleted
            FROM siphon_members
            WHERE traversal_path IN (SELECT ancestor_path FROM invited_group_paths)
            GROUP BY traversal_path, id
            HAVING _siphon_deleted = false
          ),
          member_roles AS (
            SELECT
              traversal_path,
              id,
              argMax(occupies_seat, _siphon_replicated_at) AS occupies_seat,
              argMax(_siphon_deleted, _siphon_replicated_at) AS _siphon_deleted
            FROM siphon_member_roles
            WHERE id IN (SELECT member_role_id FROM members)
            GROUP BY traversal_path, id
            HAVING _siphon_deleted = false
          ),
          namespace_bans AS (
            SELECT
              traversal_path,
              id,
              argMax(namespace_id, _siphon_replicated_at) AS root_namespace_id,
              argMax(user_id, _siphon_replicated_at) AS user_id,
              argMax(_siphon_deleted, _siphon_replicated_at) AS _siphon_deleted
            FROM siphon_namespace_bans
            WHERE startsWith(traversal_path, {traversal_path:String})
            GROUP BY traversal_path, id
            HAVING _siphon_deleted = false
          ),
          link_memberships AS (
            SELECT
              m.user_id AS user_id,
              -- Unlike project links, group links can be Minimal Access. Treating them as Guest links bills
              -- their members on Premium but not on Ultimate, like billed_shared_group_members.
              greatest(least(m.access_level, p.group_access), {guest:Int64}) AS access_level,
              m.access_level = {guest:Int64}
                AND (p.group_access > {guest:Int64} OR (p.group_access = {guest:Int64} AND p.link_has_custom_role))
                AND m.member_role_id IN (SELECT id FROM member_roles WHERE occupies_seat = true) AS custom_billable_seat
            FROM members AS m
            INNER JOIN invited_group_paths AS p ON p.ancestor_path = m.traversal_path
            WHERE m.source_type = 'Namespace'
            AND m.type = 'GroupMember'
            AND m.state = {member_state:Int8}
            AND m.requested_at IS NULL
            AND m.invite_token IS NULL
            AND m.access_level > {minimal_access:Int64}
            AND (m.user_id, p.shared_root_id) NOT IN (SELECT user_id, root_namespace_id FROM namespace_bans)
          ),
          user_highest_role AS (
            SELECT
              user_id,
              max(access_level) AS access_level
            FROM link_memberships
            GROUP BY user_id
          ),
          users_with_custom_billable_seat AS (
            SELECT
              user_id
            FROM link_memberships
            WHERE custom_billable_seat
          ),
          users AS (
            SELECT
              id,
              argMax(state, _siphon_replicated_at) AS state,
              argMax(user_type, _siphon_replicated_at) AS user_type,
              argMax(_siphon_deleted, _siphon_replicated_at) AS _siphon_deleted
            FROM siphon_users
            WHERE id IN (SELECT user_id FROM user_highest_role)
            GROUP BY id
            HAVING _siphon_deleted = false
          ),
          user_seats AS (
            SELECT
              u.id AS user_id,
              #{seat_type_clause(hierarchy_root)}
            FROM user_highest_role AS hr
            JOIN users AS u ON hr.user_id = u.id
            WHERE u.state = {user_state:String}
            AND u.user_type IN ({user_types:Array(Int8)})
          )
          SELECT
            groupArrayIf(user_id, seat_type = {base_seat:Int8}) AS base_seat_user_ids,
            groupArrayIf(user_id, seat_type = {planner_seat:Int8}) AS planner_seat_user_ids,
            groupArrayIf(user_id, seat_type = {free_seat:Int8}) AS free_seat_user_ids
          FROM user_seats;
        CH
      end

      def seat_type_clause(hierarchy_root)
        if hierarchy_root.gitlab_subscription&.exclude_guests?
          <<~CH
              multiIf((hr.access_level > {planner:Int64} OR hr.user_id IN (SELECT user_id FROM users_with_custom_billable_seat)), {base_seat:Int8}, hr.access_level = {planner:Int64}, {planner_seat:Int8}, {free_seat:Int8}) AS seat_type
          CH
        else
          <<~CH
              if(hr.access_level > {minimal_access:Int64}, {base_seat:Int8}, {free_seat:Int8}) AS seat_type
          CH
        end
      end
    end
  end
end
