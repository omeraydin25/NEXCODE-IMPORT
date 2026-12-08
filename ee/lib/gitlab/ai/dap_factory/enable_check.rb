# frozen_string_literal: true

module Gitlab
  module Ai
    module DapFactory
      # Checks a project before a Software Factory is enabled. It runs no queries: the caller loads the data.
      class EnableCheck
        Setting = Data.define(:enabled, :locked, :available)

        Result = Data.define(:errors, :warnings, :flows_to_enable, :settings_to_enable) do
          def valid?
            errors.empty?
          end
        end

        # The Review stage starts from merge request events, so only it needs the review settings.
        SETTINGS_STAGE = 'review'

        PLACEHOLDER_STAGE_FLOW = /\Astages\.(?<stage>[a-z_]+)\.flow\z/

        def initialize(definition:, configuration:)
          @definition = definition
          @configuration = configuration
        end

        # @note These are the flows of the triggers that would be built, so a flow in `requires` counts only when
        #   an enabled Stage uses it.
        def flows
          needed_flows.keys
        end

        # @note `enabled_flows` holds the values from {#flows} that the project can run, and `project_settings` maps
        #   each setting in the definition's `requires` to a {Setting}.
        def execute(enabled_flows:, custom_flows_allowed:, project_settings:)
          errors, flows_to_enable = check_flows(enabled_flows.to_set, custom_flows_allowed)
          warnings, settings_to_enable = check_settings(project_settings)

          Result.new(errors: errors.freeze, warnings: warnings.freeze, flows_to_enable: flows_to_enable.uniq.freeze,
            settings_to_enable: settings_to_enable.freeze)
        end

        private

        attr_reader :definition, :configuration

        def needed_flows
          @needed_flows ||= definition.triggers.each_with_object({}) do |trigger, found|
            next unless built?(trigger)

            flow, path = trigger_flow(trigger)
            found[flow] ||= path
          end
        end

        def built?(trigger)
          stage = configuration.stage(trigger.needed_stage)
          return false unless trigger.stage ? stage.runs_flow? : stage.enabled?

          trigger.only_if.nil? || configuration.status(placeholder(trigger.only_if).delete_prefix('status.')).present?
        end

        def trigger_flow(trigger)
          stage_key = placeholder(trigger.flow)&.match(PLACEHOLDER_STAGE_FLOW)&.[](:stage)
          return [definition.flow(trigger.flow), nil] unless stage_key

          picked = configuration.stage(stage_key).flow
          picked ? [picked, "stages.#{stage_key}.flow"] : [definition.default_flow_for(stage_key), nil]
        end

        # @note Flows the file picks are checked by `ProjectChecker`, and by item type in the caller.
        def check_flows(enabled_flows, custom_flows_allowed)
          errors = []
          flows_to_enable = []

          needed_flows.each do |flow, path|
            reference = foundational_reference(flow)

            if reference
              flows_to_enable << reference unless enabled_flows.include?(flow)
            elsif catalog_fallback?(flow)
              errors << catalog_fallback_error(flow, enabled_flows, custom_flows_allowed)
            elsif path.nil?
              errors << flow_error(:unknown_flow, s_('DapSoftwareFactory|%{flow} is not a foundational flow.'),
                flow)
            end
          end

          [errors.compact, flows_to_enable]
        end

        def catalog_fallback?(flow)
          flow.is_a?(Definition::Flow) && flow.catalog_name.present?
        end

        def catalog_fallback_error(flow, enabled_flows, custom_flows_allowed)
          if !custom_flows_allowed
            flow_error(:custom_flows_disabled,
              s_('DapSoftwareFactory|%{flow} is a custom flow, and custom flows are turned off for this group.'), flow)
          elsif enabled_flows.exclude?(flow)
            flow_error(:flow_not_enabled,
              s_('DapSoftwareFactory|%{flow} has not been turned on for this project. To use this flow, turn it ' \
                'on in the AI Catalog first.'), flow)
          end
        end

        def foundational_reference(flow)
          reference = flow.is_a?(Definition::Flow) ? flow.foundational : flow
          return unless reference.is_a?(String)

          ::Ai::Catalog::FoundationalFlow.find_by_reference(reference)&.foundational_flow_reference # rubocop:disable Gitlab/Ai/AvoidFoundationalFlowStringLookup -- the reference comes from the definition or the project's file, and FoundationalFlow is an in-memory FixedItemsModel, so this runs no SQL
        end

        def check_settings(project_settings)
          warnings = []
          settings_to_enable = []
          return [warnings, settings_to_enable] unless configuration.stage(SETTINGS_STAGE).runs_flow?

          definition.requires['project_settings'].each do |name|
            setting = project_settings.fetch(name)
            next if setting.enabled

            if !setting.available
              warnings << Message.new(nil, :setting_unavailable,
                format(s_('DapSoftwareFactory|%{setting} is not available for this project.'), setting: name))
            elsif setting.locked
              warnings << Message.new(nil, :setting_locked,
                format(s_("DapSoftwareFactory|%{setting} is turned off and locked by the group, so it can't be " \
                  "turned on."), setting: name))
            else
              settings_to_enable << name
            end
          end

          [warnings, settings_to_enable]
        end

        def flow_error(code, message, flow)
          Message.new(nil, code, format(message, flow: flow.catalog_name || flow.foundational))
        end

        def placeholder(value)
          value.match(Definition::PLACEHOLDER)&.[](:name)
        end
      end
    end
  end
end
