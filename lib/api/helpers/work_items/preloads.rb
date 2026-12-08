# frozen_string_literal: true

module API
  module Helpers
    module WorkItems
      module Preloads
        # What a work item's :read_work_item check reads. The author is for IssuablePolicy's hidden and
        # is_author conditions.
        WORK_ITEM_POLICY_PRELOADS = [
          :author,
          { project: [:project_feature, :organization, :group, { namespace: :route }] },
          { namespace: { parent: :route } }
        ].freeze

        # For a work item that the response shows with its own namespace, whose full_path reads that namespace's route.
        WORK_ITEM_POLICY_AND_NAMESPACE_PRELOADS = (WORK_ITEM_POLICY_PRELOADS + [{ namespace: :route }]).freeze

        NOTE_REFERENCE_PRELOADS = %i[author project noteable updated_by system_note_metadata].freeze

        # Fields shown only when the user can read a linked work item, keyed by that work item's association.
        # FIELD_PRELOADS loads each linked work item with what its read check needs, and
        # preload_read_authorization preloads the user's access to them.
        LINKED_WORK_ITEM_FIELDS = {
          moved_to: %i[moved_to_id moved_to_work_item_url],
          duplicated_to: %i[duplicated_to_work_item_url]
        }.freeze

        FEATURE_PRELOADS = {
          description: [:last_edited_by],
          assignees: [:assignees],
          labels: [:labels],
          milestone: [{ milestone: [{ group: :route }, { project: { namespace: :route } }] }],
          start_and_due_date: [:dates_source],
          time_tracking: [{ timelogs: :user }],
          error_tracking: [:sentry_issue],
          # A parent can be in another project, so it gets the read check's preloads
          hierarchy: [{ work_item_parent: WORK_ITEM_POLICY_AND_NAMESPACE_PRELOADS }],
          notifications: [:issue_assignees]
        }.freeze

        PROJECT_FEATURE_PRELOADS = {}.freeze

        GROUP_FEATURE_PRELOADS = {}.freeze

        FIELD_PRELOADS = {
          author: [:author],
          closed_by: [:closed_by],
          promoted_to_epic_url: [:work_item_transition],
          web_url: [:author],
          web_path: [:author],
          namespace: [{ namespace: :route }]
        }.merge(
          LINKED_WORK_ITEM_FIELDS.flat_map do |association, fields|
            fields.map { |field| [field, [{ association => WORK_ITEM_POLICY_PRELOADS }]] }
          end.to_h
        ).freeze

        PROJECT_FIELD_PRELOADS = {
          create_note_email: [:project],
          external_author: [:project],
          reference: [{ namespace: :route }, { project: :namespace }],
          web_url: [{ namespace: :route }, { project: :namespace }],
          web_path: [{ namespace: :route }, { project: :namespace }],
          user_permissions: [:project],
          features: [:project]
        }.freeze

        GROUP_FIELD_PRELOADS = {
          reference: [{ namespace: :route }],
          web_url: [{ namespace: :route }],
          web_path: [{ namespace: :route }],
          user_permissions: [:namespace],
          features: [{ namespace: :route }]
        }.freeze

        def preload_associations_for(field_keys, feature_keys, resource_parent)
          is_project = resource_parent.is_a?(::Project)

          context_field_preloads, context_feature_preloads =
            if is_project
              [PROJECT_FIELD_PRELOADS, PROJECT_FEATURE_PRELOADS]
            else
              [GROUP_FIELD_PRELOADS, GROUP_FEATURE_PRELOADS]
            end

          field_preloads = field_keys.flat_map do |field|
            FIELD_PRELOADS.fetch(field, []) + context_field_preloads.fetch(field, [])
          end

          feature_preloads = feature_keys.flat_map do |feature|
            FEATURE_PRELOADS.fetch(feature, []) + context_feature_preloads.fetch(feature, [])
          end

          (field_preloads + feature_preloads).uniq
        end

        def build_work_items_relation(resource_parent, preloads: [])
          work_items_relation = ::WorkItems::WorkItemsFinder.new(
            current_user,
            work_items_finder_params(resource_parent)
          ).execute

          return work_items_relation if preloads.blank?

          work_items_relation.preload(*preloads) # rubocop:disable CodeReuse/ActiveRecord -- Preloading associations for API response
        end

        # Token boundary for the list routes. With include_ancestors the finder searches from the root
        # ancestor, so the token must cover the root. Any truthy value checks against the root, which is
        # stricter: a token that covers the root also covers the group, but not the other way round.
        def work_items_list_boundary(container)
          include_ancestors = params[:include_ancestors]
          return container unless container.is_a?(::Group) && include_ancestors

          container.root_ancestor
        end

        # Resolves a `namespaces/:id` route param: user namespaces are rejected, project namespaces
        # resolve to their project, group namespaces are used directly.
        def resolve_namespace_resource_parent!(resource_parent_id)
          namespace = find_namespace_by_path(resource_parent_id.to_s, allow_project_namespaces: true)
          return resolve_group_access!(namespace) if namespace.is_a?(::Group)

          namespace = resolve_namespace_access!(namespace)
          not_found!('Namespace') if namespace.is_a?(::Namespaces::UserNamespace)

          record_resource_parent_context(namespace.project)
        end

        # `namespaces/:id` resolves its parent from a namespace path, so `user_project` and
        # `user_group` do not apply. Set the same ivars they would, so API::API logs the parent.
        # rubocop:disable Gitlab/ModuleWithInstanceVariables -- mirrors user_project/user_group in API::Helpers
        def record_resource_parent_context(resource_parent)
          if resource_parent.is_a?(::Group)
            @group ||= resource_parent
          else
            @project ||= resource_parent
          end
        end
        # rubocop:enable Gitlab/ModuleWithInstanceVariables

        # Checks :read_group like the `groups/:id` routes. The generic namespace check requires
        # membership, which would hide public groups from non-members.
        def resolve_group_access!(group)
          record_resource_parent_context(group)

          unless can?(current_user, :read_group, group)
            unauthorized! if authenticate_non_public?
            not_found!('Namespace')
          end

          check_organization_maintenance_mode_for!(group)

          group
        end

        # Resolves the work item for a `namespaces/:id/-/work_items/:iid` route.
        def work_item_for_namespace!(namespace_id, work_item_iid)
          work_item_for!(resolve_namespace_resource_parent!(namespace_id), work_item_iid)
        end

        # Resolves the work item for a project- or group-scoped route. 404s if not found or not readable.
        def work_item_for!(resource_parent, work_item_iid, preloads: [])
          find_work_item_by_iid(resource_parent, work_item_iid, preloads: preloads).tap do |work_item|
            not_found!('Work Item') unless work_item
          end
        end

        # @param work_items [Array<WorkItem>]
        # @param field_keys [Array<Symbol>]
        # @param feature_keys [Array<Symbol>]
        # @param related_only [Boolean] skip the work items themselves, for when their read check has already run
        # @return [void]
        # @note One pass for the work items and every record the response checks, because each pass re-queries
        #   every group it gets and those records usually share groups with the work items.
        def preload_read_authorization(work_items, field_keys, feature_keys, related_only: false)
          return unless current_user
          return if work_items.blank?

          subjects = read_authorization_subjects(work_items, field_keys, feature_keys)
          subjects = work_items + subjects unless related_only
          preload_policies_for(subjects.uniq)
          nil
        end

        # @param work_items [Array<WorkItem>]
        # @param field_keys [Array<Symbol>]
        # @param feature_keys [Array<Symbol>]
        # @return [Array<WorkItem, Milestone>] the related records the response renders only if the user can read them
        def read_authorization_subjects(work_items, field_keys, feature_keys)
          hierarchy_parents(work_items, feature_keys) + linked_work_items(work_items, field_keys)
        end

        # @param work_items [Array<WorkItem>]
        # @param field_keys [Array<Symbol>]
        # @return [Array<WorkItem>]
        # @note The read check matches the work items GraphQL API. The Issues REST API returns moved_to_id even
        #   when the target is unreadable.
        def linked_work_items(work_items, field_keys)
          LINKED_WORK_ITEM_FIELDS.flat_map do |association, fields|
            field_keys.intersect?(fields) ? work_items.filter_map(&association) : []
          end
        end

        def hierarchy_parents(work_items, feature_keys)
          return [] unless feature_keys.include?(:hierarchy)

          work_items.filter_map do |work_item|
            next unless work_item.has_widget?(:hierarchy)

            work_item.get_widget(:hierarchy).parent
          end
        end

        def count_preloads_for(work_items, field_keys, feature_keys)
          preloads = {}
          if field_keys.include?(:user_discussions_count)
            preloads[:user_discussions_counts] = preload_user_discussions_counts(work_items)
          end

          preloads[:award_emoji_counts] = preload_award_emoji_counts(work_items) if feature_keys.include?(:award_emoji)
          if field_keys.include?(:has_children)
            preloads[:parent_ids_with_children] = preload_parent_ids_with_children(work_items)
          end

          if feature_keys.include?(:development)
            preloads[:closing_merge_requests_counts] = preload_closing_merge_requests_counts(work_items)
            preloads[:will_auto_close_ids] = preload_will_auto_close_ids(work_items)
          end

          preloads
        end

        def build_children_relation(parent_work_item, state: nil, preloads: [])
          relation = parent_work_item.work_item_children_by_relative_position
          relation = relation.with_state(state) if state.to_s.in?(%w[opened closed])

          # Unconditionally preload what the :read_work_item policy check reads, so it doesn't N+1 when the items are
          # in other projects than the parent
          all_preloads = (preloads + WORK_ITEM_POLICY_PRELOADS).uniq
          relation.preload(*all_preloads) # rubocop:disable CodeReuse/ActiveRecord -- Preloading associations for API response
        end

        def build_linked_items_relation(work_item, state: nil, link_type: nil, preloads: [])
          # Unconditionally preload what the :read_work_item policy check reads, so it doesn't N+1 when the items are
          # in other projects than the source
          all_preloads = (preloads + WORK_ITEM_POLICY_PRELOADS).uniq

          relation = ::WorkItem.linked_items_for(work_item.id, link_type: link_type, preload: all_preloads)
          relation = relation.with_state(state) if state.to_s.in?(%w[opened closed])
          relation
        end

        def build_notes_relation(parent_work_item, notes_filter:)
          # Preload the associations Entities::Note serializes per row (author, project, noteable)
          # plus updated_by and system_note_metadata, otherwise rendering a page issues per-note
          # queries proportional to per_page.
          parent_work_item.notes
            .with_notes_filter(notes_filter)
            .preload(NOTE_REFERENCE_PRELOADS) # rubocop:disable CodeReuse/ActiveRecord -- Preloading associations for API response
            .reorder(order_options_with_tie_breaker) # rubocop:disable CodeReuse/ActiveRecord -- needed for stable ordering on `order_by` + `sort`
        end

        def build_discussion_notes_relation(parent_work_item, discussion_id)
          # Sort by id because keyset pagination needs a column with unique values, and created_at can repeat.
          # IDs increase in creation order, so this still returns the thread oldest first.
          parent_work_item.notes
            .with_discussion_ids(discussion_id)
            .preload(NOTE_REFERENCE_PRELOADS) # rubocop:disable CodeReuse/ActiveRecord -- Preloading associations for API response
            .reorder(id: :asc) # rubocop:disable CodeReuse/ActiveRecord -- keyset pagination needs a unique sort column
        end

        # Bulk-fetches Subscription rows for the given work items and current user so the
        # notifications feature entity can read each work item's subscribed state from memory
        # rather than triggering one query per item.
        def preload_notifications_subscriptions(work_items, feature_keys)
          return {} unless current_user && feature_keys.include?(:notifications) && work_items.present?

          ::Subscription
            .for_subscribables(work_items.map(&:id), ::WorkItem.polymorphic_name)
            .for_user(current_user)
            .index_by(&:subscribable_id)
        end

        private

        def find_work_item_by_iid(resource_parent, iid, preloads: [])
          relation = ::WorkItems::WorkItemsFinder.new(
            current_user,
            work_items_parent_params(resource_parent).merge(iids: [iid])
          ).execute

          relation = relation.preload(*preloads) if preloads.present? # rubocop:disable CodeReuse/ActiveRecord -- Preloading associations for API response

          relation.first
        end

        def preload_user_discussions_counts(work_items)
          return {} if work_items.empty?

          ::Note.count_for_collection(
            work_items.map(&:id),
            work_items.first.class.base_class.name,
            'COUNT(DISTINCT discussion_id) AS count'
          ).each_with_object({}) { |row, hash| hash[row.noteable_id] = row.count.to_i }
        end

        # Visibility-aware bulk count of closing merge requests keyed by work item id, so the development
        # feature entity reads each count from memory instead of issuing one query per work item.
        def preload_closing_merge_requests_counts(work_items)
          return {} if work_items.empty?

          ::MergeRequestIssue.count_for_collection(work_items.map(&:id), current_user).to_h
        end

        # Bulk-resolves will_auto_close_by_merge_request for the whole page (open + project auto-closes +
        # has an opened closing merge request) so the entity avoids an EXISTS query per work item.
        def preload_will_auto_close_ids(work_items)
          eligible = work_items.select(&:eligible_for_autoclose_by_merge_request?)
          return Set.new if eligible.empty?

          ::MergeRequestIssue.auto_close_issue_ids(eligible.map(&:id))
        end

        # Ids of the given work items that have at least one child, in one query per page rather than one
        # EXISTS per work item.
        def preload_parent_ids_with_children(work_items)
          return Set.new if work_items.empty?

          ::WorkItems::ParentLink.parent_ids_with_children(work_items.map(&:id)).to_set
        end

        def preload_award_emoji_counts(work_items)
          return {} if work_items.empty?

          awardable_type = work_items.first.class.base_class.name
          ::AwardEmoji
            .votes_for_collection(work_items.map(&:id), awardable_type)
            .each_with_object({}) do |row, hash|
              counts = hash[row.awardable_id] ||= { up: 0, down: 0 }
              key = row.name == ::AwardEmoji::UPVOTE_NAME ? :up : :down
              counts[key] = row.count.to_i
            end
        end

        def work_items_parent_params(resource_parent)
          if resource_parent.is_a?(::Project)
            { project_id: resource_parent.id }
          else
            # The finder accepts the loaded group, which saves it looking the group up again
            { group_id: resource_parent }
          end
        end

        def work_items_finder_params(resource_parent)
          declared_list_params = declared_params(include_missing: false)
          transformer = ::API::Helpers::WorkItemsFilterParams.new(
            declared_list_params,
            resource_parent: resource_parent
          )

          transformer.transform
            .merge(sort: "#{declared_list_params[:order_by]}_#{declared_list_params[:sort]}")
            .merge(work_items_parent_params(resource_parent))
        rescue ::Gitlab::WorkItems::RelativeDateFilters::ConflictError => e
          bad_request!("Only one of `#{e.key}` or `relative_date_filters[#{e.key}]` can be provided.")
        rescue ::Gitlab::RelativeDate::OutOfRangeError => e
          bad_request!(e.message)
        end

        # @param records [Array<WorkItem, Milestone>]
        # @return [void]
        def preload_policies_for(records)
          parents = records.map(&:resource_parent)
          projects = parents.grep(::Project)
          ::Preloaders::UserMaxAccessLevelInProjectsPreloader.new(projects, current_user).execute if projects.any?

          groups = parents.grep(::Group) + projects.map(&:namespace).grep(::Group)
          ::Preloaders::GroupPolicyPreloader.new(groups, current_user).execute if groups.any?
          nil
        end
      end
    end
  end
end

API::Helpers::WorkItems::Preloads.prepend_mod
