# frozen_string_literal: true

module Govern
  module PolicyEngine
    module Impact
      module Evaluators
        # Decides whether a project violates a set of setting_validation rules, read
        # from the violation details the store derives for them. It reads the same
        # settings document the engine evaluates and applies the same equality the
        # compiled rule does.
        class Settings
          Demand = Data.define(:setting, :expected)

          # Nil when a detail names no project setting or no expected value: an evaluator
          # missing a rule would read the whole set as compliant.
          def self.from_violation_details(details)
            demands = details.map do |detail|
              setting = SettingDrift.setting_for(detail[:path])
              Demand.new(setting: setting, expected: detail[:expected]) if setting && detail.key?(:expected)
            end
            return if demands.empty? || demands.any?(&:nil?)

            new(demands)
          end

          def initialize(demands)
            @demands = demands
          end

          def preloads
            ProjectSettingsContext::PRELOAD_ASSOCIATIONS
          end

          def violates?(project)
            settings = ProjectSettingsContext.settings_for(project)

            demands.any? { |demand| violated?(demand, settings) }
          end

          private

          attr_reader :demands

          # The compiled rule reads through `object.get(..., null)` with a `!= null`
          # guard, so an absent key and a stored NULL both stay compliant.
          def violated?(demand, settings)
            actual = settings[demand.setting]
            return false if actual.nil?

            actual != demand.expected
          end
        end
      end
    end
  end
end
