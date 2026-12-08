# frozen_string_literal: true

module Govern
  module PolicyEngine
    # One drifted setting, read out of a fired target of a decision. The target
    # names the setting by its dotted context path, which GOVERN-017 fixes as the
    # contract between a policy and an enforcement point, and the writer needs
    # the bare name the project row carries.
    class SettingDrift
      PATH_SEPARATOR = '.'

      attr_reader :setting, :expected, :actual

      # A target that names no project setting gives nothing to write: a custom
      # Rego rule may report no path at all, and a path under another subject is
      # not this writer's to converge.
      def self.from_decision(decision)
        ViolationDetails.fired_targets(decision).filter_map do |target|
          setting = setting_for(target&.dig(:path))
          new(setting, target) if setting
        end
      end

      # The demands a policy declared when it was saved. A demand
      # without an expected value declares nothing to write.
      def self.from_declared(details)
        Array(details).filter_map do |detail|
          target = detail.to_h.symbolize_keys
          next if target[:expected].nil?

          setting = setting_for(target[:path])
          new(setting, target) if setting
        end
      end

      # Nil for any path that is not a project setting: a path under another
      # subject, or nested below a setting.
      def self.setting_for(path)
        return unless path.is_a?(String)

        *prefix, setting = path.split(PATH_SEPARATOR)
        setting if prefix == ProjectSettingsContext::SETTINGS_PATH && setting.present?
      end

      def initialize(setting, target)
        @setting = setting
        @expected = target[:expected]
        @actual = target[:actual]
        @actual_recorded = target.key?(:actual)
      end

      # True when the setting holds a third value now. Someone changed it after
      # the evaluation, and a write would undo that change unseen.
      def changed_since_evaluation?(current)
        @actual_recorded && current != actual
      end
    end
  end
end
