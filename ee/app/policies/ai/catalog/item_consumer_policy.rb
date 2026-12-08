# frozen_string_literal: true

module Ai
  module Catalog
    class ItemConsumerPolicy < ::BasePolicy
      delegate { @subject.project }
      delegate { @subject.group }

      condition(:third_party_flow_blocked, scope: :subject) do
        @subject.third_party_flow_blocked_for?(@subject.container)
      end

      condition(:software_factory, scope: :subject) do
        @subject.item.software_factory?
      end

      condition(:ai_catalog_dap_factories_enabled, scope: :subject) do
        ::Feature.enabled?(:ai_catalog_dap_factories, @subject.container) &&
          ::Feature.enabled?(:ai_catalog_dap_factories, ::Project.actor_from_id(@subject.item.project_id))
      end

      condition(:foundational_flow, scope: :subject) do
        @subject.item.foundational_flow?
      end

      condition(:foundational_flows_available, scope: :subject) do
        ::Ai::Catalog::FoundationalFlows::ContainerFlows.new(@subject.container).available?
      end

      condition(:foundational_flow_in_allowlist, scope: :subject) do
        container = @subject.container
        container.enabled_flow_catalog_item_ids.include?(@subject.item.id)
      end

      condition(:beta_foundational_flow, scope: :subject) do
        @subject.item.foundational_flow? &&
          ::Ai::Catalog::FoundationalFlow.beta?(@subject.item.foundational_flow_reference)
      end

      condition(:beta_features_enabled, scope: :subject) do
        if ::Gitlab::Saas.feature_available?(:gitlab_com_subscriptions)
          root_ancestor = @subject.project&.root_ancestor || @subject.group&.root_ancestor
          root_ancestor&.experiment_features_enabled || false
        else
          ::Gitlab::CurrentSettings.instance_level_ai_beta_features_enabled?
        end
      end

      # Bundles several setting and license checks, so it is scored to run after the
      # delegated enable rules. Otherwise it runs for users those rules already deny.
      condition(:blocked_by_settings, scope: :subject, score: 56) do
        @subject.blocked_by_settings_for?(@subject.container)
      end

      # Only a flow's job receives variables, and a gitlab_hosted_runner_only flow skips them.
      condition(:flow_variables_available, scope: :subject) do
        @subject.item.flow? && !@subject.item.foundational_flow&.gitlab_hosted_runner_only
      end

      condition(:pinned_version_available, scope: :subject) do
        @subject.pinned_version.present?
      end

      condition(:pinned_version_draft, scope: :subject) do
        @subject.pinned_version.present? && @subject.pinned_version.draft?
      end

      # Can call the AI gateway, so it is scored to run after the cheaper conditions.
      condition(:foundational_flow_blocked, scope: :subject, score: 10) do
        flow = @subject.item.foundational_flow
        flow && flow.blocked_for?(@subject.root_ancestor)
      end

      rule do
        ~pinned_version_available |
          pinned_version_draft |
          (foundational_flow & (~foundational_flows_available | ~foundational_flow_in_allowlist)) |
          third_party_flow_blocked |
          foundational_flow_blocked
      end.prevent :execute_ai_catalog_item

      rule do
        (beta_foundational_flow & ~beta_features_enabled) | blocked_by_settings
      end.prevent :execute_ai_catalog_item, :read_ai_catalog_item_consumer, :admin_ai_catalog_item_consumer,
        :read_ai_catalog_item_consumer_variable, :update_ai_catalog_item_consumer_variable

      rule { ~flow_variables_available }.policy do
        prevent :read_ai_catalog_item_consumer_variable
        prevent :update_ai_catalog_item_consumer_variable
      end

      rule { software_factory & ~ai_catalog_dap_factories_enabled }.policy do
        prevent :read_ai_catalog_item_consumer
        prevent :admin_ai_catalog_item_consumer
      end

      # A factory never runs. Its flows do, through their own consumers.
      rule { software_factory }.prevent :execute_ai_catalog_item
    end
  end
end
