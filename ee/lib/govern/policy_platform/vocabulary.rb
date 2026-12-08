# frozen_string_literal: true

module Govern
  module PolicyPlatform
    # The string ids policy-platform persists. The catalog is the source of truth
    # for what a save accepts and for display names; these constants exist so
    # code can name a value statically. Each TYPES list matches an enum in
    # vocabulary.proto or policy.proto, which vocabulary_spec.rb pins.
    module Vocabulary
      MODE_AUDIT = 'audit'
      MODE_WARN = 'warn'
      MODE_ENFORCE = 'enforce'
      MODES = [MODE_AUDIT, MODE_WARN, MODE_ENFORCE].freeze

      LIFECYCLE_STATE_ACTIVE = 'active'
      LIFECYCLE_STATE_DISABLED = 'disabled'
      LIFECYCLE_STATE_DELETED = 'deleted'
      LIFECYCLE_STATES = [LIFECYCLE_STATE_ACTIVE, LIFECYCLE_STATE_DISABLED, LIFECYCLE_STATE_DELETED].freeze

      module Triggers
        DEPLOYMENT_REQUESTED = 'deployment_requested'
        ENVIRONMENT_ADVANCED = 'environment_advanced'
        DEPLOYMENT_PROMOTED = 'deployment_promoted'
        PROJECT_SETTINGS_CHANGE_REQUESTED = 'project.before_settings_update'
        PROJECT_SETTINGS_DRIFT_CHECKED = 'project.scheduled_settings_drift_check'
        PROJECT_CREATED = 'project.after_create'
        PROJECT_TRANSFERRED = 'project.after_transfer'

        # Every trigger key policy-platform accepts; it refuses any other key with INVALID_ARGUMENT (S02).
        TYPES = [
          DEPLOYMENT_REQUESTED, ENVIRONMENT_ADVANCED, DEPLOYMENT_PROMOTED,
          PROJECT_SETTINGS_CHANGE_REQUESTED, PROJECT_SETTINGS_DRIFT_CHECKED,
          PROJECT_CREATED, PROJECT_TRANSFERRED
        ].freeze

        # What a policy author can pick. The drift check runs on a schedule and is never authored.
        ALL = (TYPES - [PROJECT_SETTINGS_DRIFT_CHECKED]).freeze

        DEPLOYMENT_TYPES = [DEPLOYMENT_REQUESTED, ENVIRONMENT_ADVANCED, DEPLOYMENT_PROMOTED].freeze

        GATE_TYPES = [*DEPLOYMENT_TYPES, PROJECT_SETTINGS_CHANGE_REQUESTED].freeze

        NAMESPACE_SCOPED_TYPES = [
          PROJECT_SETTINGS_CHANGE_REQUESTED, PROJECT_SETTINGS_DRIFT_CHECKED, PROJECT_CREATED, PROJECT_TRANSFERRED
        ].freeze

        def self.gate?(type)
          GATE_TYPES.include?(type)
        end
      end

      module Actions
        BLOCK = 'block'
        REQUIRE_APPROVAL = 'require_approval'
        SET_SETTING = 'set_setting'
        LOG_AUDIT_TRAIL = 'log_audit_trail'

        TYPES = [BLOCK, REQUIRE_APPROVAL, SET_SETTING, LOG_AUDIT_TRAIL].freeze

        # The actions that write state back, which the conflict check bounds.
        WRITE_ACTIONS = [SET_SETTING].freeze
      end

      module Rules
        CUSTOM = 'custom'
        CALENDAR = 'calendar'
        ENVIRONMENT = 'environment'
        SETTING_VALIDATION = 'setting_validation'

        TYPES = [CUSTOM, CALENDAR, ENVIRONMENT, SETTING_VALIDATION].freeze
      end

      module Roles
        DEVELOPER = 'developer'
        MAINTAINER = 'maintainer'
        OWNER = 'owner'
        DEPLOYMENT_OBSERVER = 'deployment_observer'
        RELEASE_MANAGER = 'release_manager'

        TYPES = [DEVELOPER, MAINTAINER, OWNER, DEPLOYMENT_OBSERVER, RELEASE_MANAGER].freeze

        GITLAB = [DEVELOPER, MAINTAINER, OWNER].freeze
      end
    end
  end
end
