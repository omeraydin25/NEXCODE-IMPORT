# frozen_string_literal: true

module Gitlab
  module Ai
    module DapFactory
      # The factory definition (ADR 007, ADR 009): one YAML file for each version in `definitions/`. Loading checks
      # the whole file and every placeholder, so a mistake fails when the definition loads, not when a trigger fires.
      class Definition
        InvalidError = Class.new(StandardError)

        DIRECTORY = File.expand_path('definitions', __dir__)

        STAGES = Configuration::STAGES
        NEXT = 'next'

        # Temporary. Work only moves forward, except that Plan returns work to Triage, which routes the Workplan, as
        # the factory does today. Remove this when the factory gets real routing; no other backward move is allowed.
        BACKWARD_TARGETS = { 'plan' => %w[triage].freeze }.freeze

        PLACEHOLDER = /\A\$\[\[\s*(?<name>[a-z_.]+)\s*\]\]\z/
        ANY_PLACEHOLDER = /\$\[\[/

        PLACEHOLDERS = [
          *STAGES.map { |stage| "status.#{stage}" },
          'status.plan_approved',
          *STAGES.map { |stage| "stages.#{stage}.flow" },
          *STAGES.map { |stage| "stages.#{stage}.mark_merge_requests_ready" },
          'entry_work_item_type_ids'
        ].freeze
        STATUS_PLACEHOLDERS = PLACEHOLDERS.grep(/\Astatus\./).freeze
        RULE_PLACEHOLDERS = {
          'work_item' => { 'status.name' => STATUS_PLACEHOLDERS, 'work_item_type_id' => %w[entry_work_item_type_ids] }
        }.freeze

        # Settings that setup can check by itself. Feature flags stay in Ruby.
        PROJECT_SETTINGS = %w[auto_duo_code_review_enabled duo_code_review_decisions_enabled].freeze

        TOP_LEVEL_KEYS = %w[version minimum_version flows stages requires entry_work_item_types triggers].freeze
        TRIGGER_KEYS = %w[stage requires_stage only_if flow description event_types filter on_finish].freeze
        ON_FINISH_KEYS = %w[stage merge_requests_ready].freeze
        FLOW_KEYS = %w[foundational catalog].freeze

        # `foundational` is used when the instance has a foundational flow with that reference. Until then, the
        # flow is the AI Catalog flow that `catalog` names, published by that project (ADR 002, #643802).
        Flow = Data.define(:key, :foundational, :catalog_project, :catalog_name)
        OnFinish = Data.define(:stage, :merge_requests_ready) do
          def next_stage?
            stage == NEXT
          end
        end
        Trigger = Data.define(:key, :stage, :requires_stage, :only_if, :flow, :description, :event_types, :filter,
          :on_finish) do
          def needed_stage
            stage || requires_stage
          end
        end

        attr_reader :version, :minimum_version, :flows, :stage_flows, :requires, :entry_work_item_types, :triggers

        class << self
          def current
            @current ||= all.max_by(&:version)
          end

          def all
            @all ||= Dir[File.join(DIRECTORY, 'v*.yml')].map do |path|
              load_file(path).tap do |definition|
                name = File.basename(path)
                next if name == "v#{definition.version}.yml"

                raise InvalidError, "#{name}: version #{definition.version} must match the file name"
              end
            end
          end

          def load_file(path)
            new(YAML.safe_load_file(path), source: File.basename(path))
          end

          def reset!
            @current = nil
            @all = nil
          end
        end

        def initialize(data, source: 'definition')
          @source = source
          read(deep_freeze(data.deep_dup))
          freeze
        end

        def flow(key)
          flows[key]
        end

        def default_flow_for(stage)
          flows[stage_flows[stage]] if stage_flows.key?(stage)
        end

        # @return [Boolean] false for a Stage with no flow, such as Verify or Ship, which must be manual if enabled
        def flow_stage?(stage)
          stage_flows.key?(stage)
        end

        # @return [Array<(Trigger, String)>] each trigger that sends work to a Stage by name, with that Stage
        def targets
          triggers.filter_map do |trigger|
            target = trigger.on_finish&.stage
            [trigger, target] if target && target != NEXT
          end
        end

        private

        attr_reader :source

        def read(data)
          invalid!('must be a mapping') unless data.is_a?(Hash)
          unknown!(nil, data, TOP_LEVEL_KEYS)
          check_placeholders(nil, data.except('triggers'))

          @version = read_version(data, 'version')
          @minimum_version = read_version(data, 'minimum_version')
          invalid!('minimum_version cannot be above version') if minimum_version > version

          @flows = read_flows(data['flows'])
          @stage_flows = read_stage_flows(data['stages'])
          @requires = read_requires(data['requires'])
          @entry_work_item_types = read_strings('entry_work_item_types', data['entry_work_item_types'])
          @triggers = read_triggers(data['triggers'])
        end

        def read_version(data, key)
          value = data[key]
          invalid!("#{key} must be a positive integer") unless value.is_a?(Integer) && value > 0

          value
        end

        def read_flows(value)
          mapping!('flows', value).to_h do |key, flow|
            path = "flows.#{key}"
            mapping!(path, flow)
            unknown!(path, flow, FLOW_KEYS)
            invalid!("#{path} needs foundational or catalog") unless flow['foundational'] || flow['catalog']

            reference = flow['foundational']
            if reference && !reference.to_s.match?(Validator::FOUNDATIONAL_REFERENCE)
              invalid!("#{path}.foundational is not a foundational flow reference")
            end

            catalog = flow['catalog'] && mapping!("#{path}.catalog", flow['catalog'])
            if catalog && (catalog.keys.sort != %w[name project] || !catalog.values.all?(String))
              invalid!("#{path}.catalog needs project and name")
            end

            [key, Flow.new(key: key, foundational: reference, catalog_project: catalog&.dig('project'),
              catalog_name: catalog&.dig('name'))]
          end.freeze
        end

        def read_stage_flows(value)
          mapping!('stages', value).to_h do |stage, settings|
            path = "stages.#{stage}"
            invalid!("#{path} is not a Stage") unless STAGES.include?(stage)
            mapping!(path, settings)
            unknown!(path, settings, %w[flow])
            invalid!("#{path}.flow is not a flow of the definition") unless flows.key?(settings['flow'])

            [stage, settings['flow']]
          end.freeze
        end

        def read_requires(value)
          requires = mapping!('requires', value)
          unknown!('requires', requires, %w[flows_enabled project_settings])

          flows_enabled = read_strings('requires.flows_enabled', requires['flows_enabled'] || [])
          (flows_enabled - flows.keys).each { |key| invalid!("requires.flows_enabled: #{key} is not a flow") }

          settings = read_strings('requires.project_settings', requires['project_settings'] || [])
          (settings - PROJECT_SETTINGS).each { |key| invalid!("requires.project_settings: #{key} is not supported") }

          { 'flows_enabled' => flows_enabled, 'project_settings' => settings }.freeze
        end

        def read_triggers(value)
          mapping!('triggers', value).map { |key, trigger| read_trigger(key, trigger) }.freeze
        end

        def read_trigger(key, trigger)
          path = "triggers.#{key}"
          check_placeholder('triggers', key, [])
          mapping!(path, trigger)
          unknown!(path, trigger, TRIGGER_KEYS)

          stage = trigger['stage']
          requires_stage = trigger['requires_stage']
          invalid!("#{path} needs exactly one of stage and requires_stage") unless stage.nil? ^ requires_stage.nil?
          invalid!("#{path}: #{stage || requires_stage} is not a Stage") unless STAGES.include?(stage || requires_stage)

          event_types = read_strings("#{path}.event_types", trigger['event_types'])
          event_types.each do |event|
            invalid!("#{path}: #{event} is not an event type") unless ::Ai::FlowTrigger::EVENT_TYPES.key?(event.to_sym)
          end

          filter = mapping!("#{path}.filter", trigger['filter'])
          (filter.keys - event_types).each { |event| invalid!("#{path}.filter.#{event} is not one of its event types") }

          invalid!("#{path}.description must be text") unless trigger['description'].is_a?(String)

          check_placeholders(path, trigger.except('flow', 'only_if', 'filter', 'on_finish'))
          check_filter_placeholders("#{path}.filter", filter)

          Trigger.new(key: key, stage: stage, requires_stage: requires_stage,
            only_if: read_only_if(path, trigger['only_if']), flow: read_trigger_flow(path, stage, trigger['flow']),
            description: trigger['description'], event_types: event_types, filter: filter,
            on_finish: read_on_finish(path, stage, event_types, trigger['on_finish']))
        end

        def read_only_if(path, value)
          return if value.nil?
          return value if STATUS_PLACEHOLDERS.include?(placeholder_name(value))

          invalid!("#{path}.only_if must be a $[[ status.<key> ]] placeholder")
        end

        def read_trigger_flow(path, stage, value)
          name = placeholder_name(value)
          return value if name && stage && name == "stages.#{stage}.flow" && flow_stage?(stage)
          return value if !name && flows.key?(value)

          invalid!("#{path}.flow must be a flow of the definition, or $[[ stages.<its stage>.flow ]]")
        end

        def read_on_finish(path, trigger_stage, event_types, value)
          return if value.nil?

          path = "#{path}.on_finish"
          mapping!(path, value)
          unknown!(path, value, ON_FINISH_KEYS)
          invalid!("#{path} needs a trigger of a Stage") if trigger_stage.nil?
          invalid!("#{path} needs the work_item event type") unless event_types == ['work_item']

          stage = value['stage']
          unless stage == NEXT || BACKWARD_TARGETS.fetch(trigger_stage, []).include?(stage)
            invalid!("#{path}.stage must be next. The only other target is the temporary return from Plan to Triage")
          end

          ready = value.fetch('merge_requests_ready', false)
          stage_setting = "stages.#{trigger_stage}.mark_merge_requests_ready" if flow_stage?(trigger_stage)
          valid = [true, false].include?(ready) || (stage_setting && placeholder_name(ready) == stage_setting)
          unless valid
            invalid!("#{path}.merge_requests_ready must be true, false or " \
              "$[[ stages.<its stage>.mark_merge_requests_ready ]]")
          end

          OnFinish.new(stage: stage, merge_requests_ready: ready)
        end

        def check_placeholders(path, value, allowed = [])
          case value
          when Hash
            value.each do |key, nested|
              check_placeholder(path, key, [])
              check_placeholders(join(path, key), nested, allowed)
            end
          when Array then value.each { |nested| check_placeholders(path, nested, allowed) }
          when String then check_placeholder(path, value, allowed)
          end
        end

        def check_filter_placeholders(path, filter)
          filter.each do |event, settings|
            rules = settings['rules'] if settings.is_a?(Hash) && settings['rules'].is_a?(Array)
            next check_placeholders(join(path, event), settings) unless rules

            check_placeholders(join(path, event), settings.except('rules'))
            rules.each { |rule| check_rule_placeholders(join(path, "#{event}.rules"), event, rule) }
          end
        end

        def check_rule_placeholders(path, event, rule)
          return check_placeholders(path, rule) unless rule.is_a?(Hash)

          allowed = RULE_PLACEHOLDERS.dig(event, rule['field']) || []
          check_placeholders(path, rule.except('value'))
          check_placeholders(join(path, 'value'), rule['value'], allowed)
        end

        def check_placeholder(path, value, allowed)
          return unless value.is_a?(String) && value.match?(ANY_PLACEHOLDER)

          name = placeholder_name(value)
          invalid!("#{path}: a placeholder must be the whole value") unless name
          invalid!("#{path}: #{name} is not a placeholder") unless PLACEHOLDERS.include?(name)
          invalid!("#{path}: #{name} cannot be used here") unless allowed.include?(name)
        end

        def deep_freeze(value)
          case value
          when Hash then value.each_value { |nested| deep_freeze(nested) }
          when Array then value.each { |nested| deep_freeze(nested) }
          end

          value.freeze
        end

        def placeholder_name(value)
          value.is_a?(String) && value.match(PLACEHOLDER)&.[](:name)
        end

        def read_strings(path, value)
          invalid!("#{path} must be a list of text") unless value.is_a?(Array) && value.all?(String)

          value.freeze
        end

        def mapping!(path, value)
          invalid!("#{path} must be a mapping") unless value.is_a?(Hash)

          value
        end

        def unknown!(path, hash, known)
          (hash.keys - known).each { |key| invalid!("#{join(path, key)} is not a known key") }
        end

        def join(path, key)
          [path, key].compact.join('.')
        end

        def invalid!(message)
          raise InvalidError, "#{source}: #{message}"
        end
      end
    end
  end
end
