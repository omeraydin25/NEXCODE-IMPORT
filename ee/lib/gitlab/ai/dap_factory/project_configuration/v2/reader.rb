# frozen_string_literal: true

module Gitlab
  module Ai
    module DapFactory
      class ProjectConfiguration
        module V2
          class Reader
            MAX_UNKNOWN_KEYS = 20
            TOP_LEVEL_KEYS = %w[schema name description visibility status stages].freeze
            STAGE_KEYS = %w[enabled manual checkpoint flow mark_merge_requests_ready metadata].freeze
            REVIEW_KEYS = ::Ai::FlowTriggers::FixLoop::Config::KEYS
            FLOW_SETTINGS = %w[flow checkpoint mark_merge_requests_ready metadata].freeze
            MAX_STATUS_LENGTH = 32

            def initialize(content, data)
              @content = content
              @data = data
              @errors = []
              @warnings = []
            end

            def read
              warn_unknown_keys(nil, data, TOP_LEVEL_KEYS)
              name = read_name(data['name'])
              texts = %w[description visibility].index_with { |key| read_optional_text(key) }

              statuses = read_statuses(data['status'])
              stages = read_stages(data['stages'], statuses || {})
              review = read_review(data['stages'])

              finish(stages && errors.empty? ? build_configuration(name, texts, stages, statuses, review) : nil)
            end

            private

            attr_reader :content, :data, :errors, :warnings

            def finish(configuration)
              Result.new(configuration: configuration, errors: errors.freeze, warnings: warnings.freeze)
            end

            def build_configuration(name, texts, stages, statuses, review)
              ProjectConfiguration.new(schema: Parser::SCHEMA, name: name, description: texts['description'],
                visibility: texts['visibility'], stages: stages,
                plan_approved_status: statuses[PLAN_APPROVED], review: review,
                yaml: content)
            end

            def read_name(value)
              name = read_text(value)
              return name if name.present?

              error('name', :missing_name, s_('DapSoftwareFactory|Add a name for the Software Factory.'))
            end

            def read_optional_text(key)
              value = data[key]
              return if value.nil?

              text = read_text(value)
              return text unless text.nil?

              error(key, :invalid_text, format(s_('DapSoftwareFactory|`%{key}` must be text.'), key: key))
            end

            def read_text(value)
              value.to_s.strip if value.is_a?(String) || value.is_a?(Numeric) || value == true || value == false
            end

            def error(path, code, message)
              errors << Message.new(path: path, code: code, message: message)
              nil
            end

            def warning(path, code, message)
              warnings << Message.new(path: path, code: code, message: message)
            end

            def warn_unknown_keys(path, hash, known)
              unknown = key_names(hash) - known

              unknown.first(MAX_UNKNOWN_KEYS).each do |key|
                key_path = [path, key].compact.join('.')
                warning(key_path, :unknown_key,
                  format(s_('DapSoftwareFactory|%{key} is not a known setting and is ignored.'), key: key_path))
              end

              omitted = unknown.size - MAX_UNKNOWN_KEYS
              return unless omitted > 0

              warning(path, :unknown_keys_omitted,
                format(ns_('DapSoftwareFactory|%{count} more unknown setting is ignored.',
                  'DapSoftwareFactory|%{count} more unknown settings are ignored.', omitted), count: omitted))
            end

            def key_names(hash)
              hash.keys.map { |key| key.is_a?(String) ? key : key.inspect }
            end

            def read_statuses(value)
              return {} if value.nil?

              unless value.is_a?(Hash)
                return error('status', :invalid_status_block,
                  s_('DapSoftwareFactory|The status block must be a mapping from stage to work item status.'))
              end

              warn_unknown_keys('status', value, STATUS_KEYS)

              STATUS_KEYS.select { |key| value.key?(key) }.index_with do |key|
                read_status("status.#{key}", value[key])
              end
            end

            def read_status(path, value)
              value = value.strip if value.is_a?(String)
              return value if value.is_a?(String) && value.present? && value.length <= MAX_STATUS_LENGTH

              error(path, :invalid_status, s_('DapSoftwareFactory|The status must be the name of a work item status.'))
            end

            def read_stages(value, statuses)
              value = {} if value.nil?

              unless value.is_a?(Hash)
                return error('stages', :invalid_stages, s_('DapSoftwareFactory|The stages block must be a mapping.'))
              end

              check_stage_keys(value)

              STAGES.map do |key|
                next Stage.disabled(key, status: statuses[key]) unless value.key?(key)

                read_stage(key, value[key], statuses[key])
              end
            end

            def check_stage_keys(value)
              unknown = key_names(value) - STAGES
              unknown.first(MAX_UNKNOWN_KEYS).each do |key|
                error("stages.#{key}", :unknown_stage,
                  format(s_('DapSoftwareFactory|%{key} is not a Software Factory stage. The stages are: %{stages}.'),
                    key: key, stages: STAGES.join(', ')))
              end

              return unless unknown.size > MAX_UNKNOWN_KEYS

              omitted = unknown.size - MAX_UNKNOWN_KEYS
              error('stages', :unknown_stages_omitted,
                format(ns_('DapSoftwareFactory|%{count} more key is not a Software Factory stage.',
                  'DapSoftwareFactory|%{count} more keys are not Software Factory stages.', omitted), count: omitted))
            end

            def read_stage(key, value, status)
              path = "stages.#{key}"
              value = {} if value.nil?

              unless value.is_a?(Hash)
                return error(path, :invalid_stage, format(s_('DapSoftwareFactory|`%{stage}` must be a mapping.'),
                  stage: path))
              end

              warn_unknown_keys(path, value, key == 'review' ? STAGE_KEYS + REVIEW_KEYS : STAGE_KEYS)

              enabled = read_boolean("#{path}.enabled", value['enabled'], false)
              manual = read_boolean("#{path}.manual", value['manual'], false)
              always_checkpoint = ALWAYS_CHECKPOINT_STAGES.include?(key)
              checkpoint = read_boolean("#{path}.checkpoint", value['checkpoint'], always_checkpoint)
              ready = read_boolean("#{path}.mark_merge_requests_ready", value['mark_merge_requests_ready'], false)
              flow = read_flow("#{path}.flow", value['flow'])
              metadata = read_metadata("#{path}.metadata", value['metadata'])

              return if [enabled, manual, checkpoint, ready, flow, metadata].include?(:invalid)

              stage = Stage.new(key: key, enabled: enabled, manual: manual, checkpoint: checkpoint,
                flow: flow, mark_merge_requests_ready: ready, metadata: metadata, status: status)
              check_stage(path, stage, value)
              stage
            end

            def read_boolean(path, value, default)
              return default if value.nil?
              return value if [true, false].include?(value)

              error(path, :invalid_boolean, format(s_('DapSoftwareFactory|`%{setting}` must be true or false.'),
                setting: path.split('.').last))
              :invalid
            end

            def read_flow(path, value)
              return if value.nil?
              return value if value.is_a?(Integer) && value > 0

              value = value.strip if value.is_a?(String)
              return value.to_i if value.is_a?(String) && value.match?(FlowReference::ID)
              return value if value.is_a?(String) && value.match?(FlowReference::FOUNDATIONAL)

              error(path, :invalid_flow,
                s_('DapSoftwareFactory|The flow must be the ID of a flow in the AI Catalog, or the reference of a ' \
                  'foundational flow such as developer/v1.'))
              :invalid
            end

            def read_metadata(path, value)
              return if value.nil?
              return value if value.is_a?(Hash)

              error(path, :invalid_metadata, s_('DapSoftwareFactory|`metadata` must be a mapping.'))
              :invalid
            end

            def read_review(stages)
              value = stages['review'] if stages.is_a?(Hash)
              return Review.new(reviewer: nil, max_fix_runs: nil) unless value.is_a?(Hash)

              settings = ::Ai::FlowTriggers::FixLoop::Config.from_settings(value.slice(*REVIEW_KEYS))
              settings.errors.each { |message| error('stages.review', :invalid_review, message) }
              Review.new(reviewer: settings.reviewer,
                max_fix_runs: (settings.max_fix_runs unless value['max_fix_runs'].nil?))
            end

            def check_stage(path, stage, value)
              return check_disabled_stage(path, value) unless stage.enabled?

              check_manual_stage(path, value) if stage.manual?
            end

            def check_disabled_stage(path, value)
              settings = value.compact.keys - %w[enabled]
              return if settings.empty?

              warning(path, :settings_on_disabled_stage,
                format(s_('DapSoftwareFactory|`%{stage}` is not enabled, so its settings have no effect.'),
                  stage: path))
            end

            def check_manual_stage(path, value)
              (FLOW_SETTINGS & value.compact.keys).each do |setting|
                error("#{path}.#{setting}", :setting_on_manual_stage,
                  format(s_('DapSoftwareFactory|You cannot set `%{setting}` on a manual stage, because no flow runs.'),
                    setting: setting))
              end
            end
          end
        end
      end
    end
  end
end
