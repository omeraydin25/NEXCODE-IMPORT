# frozen_string_literal: true

module Security
  module DependencyFirewall
    module EnforcementPeriods
      # Opens the period that matches the group's dependency firewall setting, closing the current one.
      class SyncService
        # @param root_group [Group]
        # @param changed_by [User, nil]
        def initialize(root_group, changed_by: nil)
          @root_group = root_group
          @changed_by = changed_by
        end

        # @return [ServiceResponse]
        def execute
          root_group.reset_namespace_settings
          target = target_for(root_group.namespace_settings.dependency_firewall_enabled)
          now = Time.current

          DependencyFirewallEnforcementPeriod.transaction do
            current = DependencyFirewallEnforcementPeriod.lock_current_for_namespace(root_group.id)
            next if current&.state == target[:state]

            current&.update!(ended_at: now)
            DependencyFirewallEnforcementPeriod.create!(
              namespace_id: root_group.id, started_at: now, changed_by_id: changed_by&.id, **target
            )
          end

          ServiceResponse.success
        rescue ActiveRecord::RecordNotUnique
          # Another sync opened a period first. Raise so Sidekiq retries unless that period already matches.
          current = DependencyFirewallEnforcementPeriod.lock_current_for_namespace(root_group.id)
          raise unless current&.state == target[:state]

          ServiceResponse.success
        end

        private

        attr_reader :root_group, :changed_by

        # @param enabled [Boolean, nil]
        # @return [Hash{Symbol => String, nil}] the state and reason of the period to open
        def target_for(enabled)
          if enabled
            { state: 'enforcing', reason: nil }
          else
            { state: 'monitoring', reason: 'toggle_off' }
          end
        end
      end
    end
  end
end
