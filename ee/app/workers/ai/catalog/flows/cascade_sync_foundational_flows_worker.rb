# frozen_string_literal: true

module Ai
  module Catalog
    module Flows
      class CascadeSyncFoundationalFlowsWorker
        include ApplicationWorker

        BATCH_SIZE = 100
        RATE_LIMITED_RETRY_DELAY = 1.hour
        # Shorter than the delay, so a retry that is limited again can schedule the next one.
        RATE_LIMITED_RETRY_LEASE_TIMEOUT = 55.minutes

        data_consistency :delayed
        feature_category :ai_abstraction_layer
        urgency :low
        worker_has_external_dependencies!
        idempotent!
        deduplicate :until_executed, if_deduplicated: :reschedule_once
        concurrency_limit -> { 10 }
        defer_on_database_health_signal :gitlab_main,
          [:namespace_settings, :project_settings, :namespaces, :projects],
          1.minute

        # @note The flow references are unused: the sync reads the current settings and flow selection when it runs.
        def self.idempotency_arguments(arguments)
          group_id, user_id, _flow_references = arguments

          [group_id, user_id]
        end

        def perform(group_id, user_id = nil, _flow_references = nil)
          # Query count seems to grow with the number of foundational flows
          # and is worth revisiting for optimization.
          # See https://gitlab.com/gitlab-org/gitlab/-/issues/598945.
          Gitlab::QueryLimiting.disable!('https://gitlab.com/gitlab-org/gitlab/-/issues/598945', new_threshold: 220)

          group = Group.find_by_id(group_id)
          return unless group

          user = user_id ? User.find_by_id(user_id) : nil

          seed_foundational_flows

          group_result = sync_groups(group, user)

          sync_projects_optimized(group, user)

          retry_later_if_rate_limited(group_result, group_id, user_id)
        end

        private

        # @note A throttled flow has no service account yet, so the sync runs again when the limit resets.
        #   The lease keeps one retry for each group, because deduplication skips scheduled jobs.
        def retry_later_if_rate_limited(result, group_id, user_id)
          return unless Array(result.payload[:failures]).any? { |failure| failure[:reason] == :rate_limited }
          return unless rate_limited_retry_lease(group_id).try_obtain

          self.class.perform_in(RATE_LIMITED_RETRY_DELAY, group_id, user_id)
        end

        def rate_limited_retry_lease(group_id)
          ::Gitlab::ExclusiveLease.new(
            "ai_catalog_cascade_sync_foundational_flows:rate_limited_retry:#{group_id}",
            timeout: RATE_LIMITED_RETRY_LEASE_TIMEOUT
          )
        end

        def seed_foundational_flows
          ::Ai::Catalog::Flows::SeedFoundationalFlowsService.new.execute
        end

        def project_namespace_iterator(group)
          cursor = { current_id: group.id, depth: [group.id] }
          Gitlab::Database::NamespaceEachBatch.new(namespace_class: Namespaces::ProjectNamespace, cursor: cursor)
        end

        def sync_groups(group, user)
          ::Ai::Catalog::Flows::SyncFoundationalFlowsService.new(
            group,
            current_user: user
          ).execute
        end

        def sync_projects_optimized(group, user)
          foundational_item_ids = Item.foundational_flow_ids
          parent_consumers = fetch_parent_consumers(group)
          catalog_items = fetch_catalog_items
          flow_triggers_by_item = build_flow_triggers_map(catalog_items)
          root_service_account_ids = nil
          # Availability depends only on the root group, which every project here shares.
          flows_available = ::Gitlab::Llm::StageCheck.available?(group.root_ancestor, :foundational_flows)

          project_namespace_iterator(group).each_batch(of: BATCH_SIZE) do |project_namespace_ids|
            projects = Project
              .by_project_namespace(project_namespace_ids)
              .with_project_setting
              .with_enabled_foundational_flow_records
              .preload(:group, :project_namespace) # rubocop:disable CodeReuse/ActiveRecord -- the settings checks read both

            eligible_projects, disabled_projects = partition_by_eligibility(projects, flows_available)

            if disabled_projects.any?
              root_service_account_ids ||= ItemConsumer.group_consumer_service_account_ids(
                group.root_ancestor, foundational_item_ids
              )

              ::Ai::Catalog::Flows::RemoveProjectFoundationalFlowsService.new(
                disabled_projects,
                catalog_item_ids: foundational_item_ids,
                current_user: user,
                root_service_account_ids: root_service_account_ids
              ).execute
            end

            # Removing works without a user; adding needs one.
            next unless user
            next if parent_consumers.empty? || catalog_items.empty?

            ::Ai::Catalog::Flows::SyncBatchFoundationalFlowsService.new(
              eligible_projects,
              parent_consumers: parent_consumers,
              catalog_items: catalog_items,
              flow_triggers_by_item: flow_triggers_by_item,
              current_user: user
            ).execute
          end
        end

        # @note Projects whose settings turn flows off are disabled. The rest are eligible only while flows are
        #   available, and are otherwise left alone.
        def partition_by_eligibility(projects, flows_available)
          eligible_projects = []
          disabled_projects = []

          projects.each do |project|
            if ::Ai::Catalog::Flows::InheritedProjectAuthorization.disabled_by_settings?(project)
              disabled_projects << project
            elsif flows_available
              eligible_projects << project
            end
          end

          [eligible_projects, disabled_projects]
        end

        def fetch_parent_consumers(group)
          target_ids = group.enabled_flow_catalog_item_ids
          return {} if target_ids.empty?

          group.root_ancestor.configured_ai_catalog_items
            .direct
            .for_catalog_items(target_ids)
            .with_service_account
            .index_by(&:ai_catalog_item_id)
        end

        def fetch_catalog_items
          Item.with_ids(Item.foundational_flow_ids).index_by(&:id)
        end

        def build_flow_triggers_map(catalog_items)
          catalog_items.transform_values do |item|
            item.foundational_flow&.triggers
          end.compact
        end
      end
    end
  end
end
