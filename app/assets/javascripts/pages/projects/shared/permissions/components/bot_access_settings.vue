<script>
import { GlFormCheckbox, GlFormInput } from '@gitlab/ui';
import GroupSelect from '~/vue_shared/components/entity_select/group_select.vue';
import ProjectSettingRow from '~/projects/settings/components/project_setting_row.vue';

export default {
  name: 'BotAccessSettings',
  components: {
    GlFormCheckbox,
    GlFormInput,
    GroupSelect,
    ProjectSettingRow,
  },
  props: {
    enabled: {
      type: Boolean,
      required: false,
      default: false,
    },
    filePatterns: {
      type: Array,
      required: false,
      default: () => [],
    },
    groupId: {
      type: Number,
      required: false,
      default: null,
    },
    rootGroupId: {
      type: Number,
      required: false,
      default: null,
    },
  },
  data() {
    return {
      botAccessEnabled: this.enabled,
      botAccessFilePatterns: this.filePatterns,
    };
  },
  computed: {
    botAccessEnabledInputName() {
      return 'project[project_setting_attributes][pipeline_execution_policy_bot_access_enabled]';
    },
    botAccessFilePatternsInputName() {
      return 'project[project_setting_attributes][pipeline_execution_policy_bot_access_file_patterns][]';
    },
    filePatternsText: {
      get() {
        return (this.botAccessFilePatterns || []).join(', ');
      },
      set(value) {
        this.botAccessFilePatterns = value
          .split(',')
          .map((p) => p.trim())
          .filter(Boolean);
      },
    },
  },
};
</script>

<template>
  <project-setting-row data-testid="bot-access-settings">
    <label>
      <h5>{{ s__('ProjectSettings|Pipeline execution policies') }}</h5>
      <input :value="botAccessEnabled" type="hidden" :name="botAccessEnabledInputName" />
      <gl-form-checkbox v-model="botAccessEnabled">
        {{ s__('ProjectSettings|Allow access to CI/CD configuration files in this project.') }}
        <template #help>
          {{
            s__(
              'ProjectSettings|When enabled, users running pipelines with pipeline execution policies from projects in the same group hierarchy can access files matching the specified patterns.',
            )
          }}
        </template>
      </gl-form-checkbox>
    </label>
    <div v-if="botAccessEnabled" class="gl-mt-3">
      <label for="bot-access-file-patterns">
        {{ s__('ProjectSettings|Allowed file patterns') }}
      </label>
      <input
        v-for="(pattern, index) in botAccessFilePatterns"
        :key="index"
        :value="pattern"
        type="hidden"
        :name="botAccessFilePatternsInputName"
      />
      <gl-form-input
        id="bot-access-file-patterns"
        v-model="filePatternsText"
        data-testid="bot-access-file-patterns-input"
      />
      <p class="gl-mt-2 gl-text-secondary">
        {{
          s__(
            'ProjectSettings|Comma-separated glob patterns for files that can be accessed (for example, ci/**/*.yml).',
          )
        }}
      </p>
      <group-select
        class="gl-mt-3"
        :label="s__('ProjectSettings|Allowed group')"
        :description="
          s__(
            'ProjectSettings|Restrict access to users from projects in this group. If not set, defaults to the root ancestor group.',
          )
        "
        :clearable="true"
        :initial-selection="groupId"
        :empty-text="s__('ProjectSettings|Use default (root ancestor group)')"
        :parent-group-i-d="rootGroupId ? String(rootGroupId) : null"
        :groups-filter="rootGroupId ? 'descendant_groups' : null"
        input-name="project[project_setting_attributes][pipeline_execution_policy_bot_access_group_id]"
        input-id="pipeline_execution_policy_bot_access_group_id"
        data-testid="bot-access-group-select"
      />
    </div>
  </project-setting-row>
</template>
