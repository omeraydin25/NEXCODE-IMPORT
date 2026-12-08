<script>
import { GlAlert, GlBadge, GlFormGroup, GlFormSelect, GlTableLite } from '@gitlab/ui';
import { createAlert, VARIANT_INFO } from '~/alert';
import { s__, sprintf } from '~/locale';

const ALERT_CONTAINER_SELECTOR = '#js-logging-field-settings';

export default {
  name: 'LoggingFieldSettings',
  components: {
    GlAlert,
    GlBadge,
    GlFormGroup,
    GlFormSelect,
    GlTableLite,
  },
  props: {
    persistedVersion: {
      type: Number,
      required: true,
    },
    persistedDualEmitTarget: {
      type: Number,
      required: false,
      default: null,
    },
    latestVersion: {
      type: Number,
      required: true,
    },
    availableVersions: {
      type: Array,
      required: true,
    },
    fieldChanges: {
      type: Object,
      required: false,
      default: () => ({}),
    },
    schemaFieldName: {
      type: String,
      required: true,
    },
    dualEmitFieldName: {
      type: String,
      required: true,
    },
  },
  data() {
    return {
      schemaVersion: this.persistedVersion,
      dualEmitTarget: this.persistedDualEmitTarget ?? '',
    };
  },
  computed: {
    schemaOptions() {
      return this.availableVersions.map((v) => ({
        value: v,
        text: this.versionLabel(v),
        disabled: v < this.persistedVersion,
      }));
    },
    dualEmitOptions() {
      return [
        { value: '', text: s__('AdminSettings|None (disabled)') },
        ...this.availableVersions
          .filter((v) => v > this.schemaVersion)
          .map((v) => ({ value: v, text: this.versionLabel(v) })),
      ];
    },
    isAtLatestVersion() {
      return this.schemaVersion === this.latestVersion;
    },
    helpTargetVersion() {
      if (this.dualEmitTarget !== '') {
        return Number(this.dualEmitTarget);
      }
      return this.schemaVersion;
    },
    helpChanges() {
      return this.fieldChanges[String(this.helpTargetVersion)] || [];
    },
    isDualEmitting() {
      return this.dualEmitTarget !== '';
    },
    showHelp() {
      return this.helpChanges.length > 0;
    },
    helpHeading() {
      if (this.isDualEmitting) {
        return sprintf(
          s__(
            'AdminSettings|When dual-emitting v%{target}, the following fields will be emitted under both old and new names:',
          ),
          {
            target: this.helpTargetVersion,
          },
        );
      }
      return sprintf(
        s__('AdminSettings|When upgrading to v%{target}, the following field names will change:'),
        {
          target: this.helpTargetVersion,
        },
      );
    },
    deprecatedHeader() {
      return this.isDualEmitting
        ? s__('AdminSettings|Also emitted as (deprecated)')
        : s__('AdminSettings|Replaces (deprecated)');
    },
    helpFields() {
      return [
        {
          key: 'standard_field',
          label: s__('AdminSettings|Standard field name'),
          tdClass: 'gl-py-1 gl-pr-4 gl-font-monospace',
        },
        {
          key: 'deprecated_fields',
          label: this.deprecatedHeader,
          tdClass: 'gl-py-1 gl-font-monospace gl-text-subtle',
        },
      ];
    },
    helpNote() {
      if (this.isDualEmitting)
        return s__(
          'AdminSettings|During dual-emit, both the standard and deprecated field names appear in every log line. Disable dual-emit to stop emitting deprecated names.',
        );
      if (this.schemaVersion > 0)
        return s__(
          'AdminSettings|After upgrading, only the standard field names will be emitted. Enable dual-emit first if you need a transition period.',
        );
      return null;
    },
  },
  watch: {
    schemaVersion(newValue, oldValue) {
      if (this.isDualEmitting && Number(this.dualEmitTarget) <= newValue) {
        this.dualEmitTarget = '';
      }

      if (newValue === this.latestVersion && oldValue !== this.latestVersion) {
        createAlert({
          message: s__(
            'AdminSettings|You are on the latest available version. Dual-emit is not available.',
          ),
          variant: VARIANT_INFO,
          containerSelector: ALERT_CONTAINER_SELECTOR,
        });
      }
    },
  },
  methods: {
    versionLabel(version) {
      if (version === this.latestVersion) {
        return sprintf(s__('AdminSettings|v%{version} (latest)'), { version });
      }
      return sprintf(s__('AdminSettings|v%{version}'), { version });
    },
    deprecatedFieldsText(fields) {
      return fields.length > 0 ? fields.join(', ') : '—';
    },
  },
};
</script>

<template>
  <div>
    <div class="gl-mb-4">
      <p class="gl-mb-2 gl-font-bold">{{ s__('AdminSettings|Current version') }}</p>
      <gl-badge variant="info" data-testid="current-version-badge">
        {{ versionLabel(persistedVersion) }}
      </gl-badge>
    </div>

    <gl-form-group
      :label="s__('AdminSettings|Schema version')"
      label-for="logging-field-schema-version"
      label-class="label-bold"
    >
      <gl-form-select
        id="logging-field-schema-version"
        v-model="schemaVersion"
        :name="schemaFieldName"
        :options="schemaOptions"
        data-testid="schema-version-select"
      />
    </gl-form-group>

    <gl-form-group
      :label="s__('AdminSettings|Dual-emit target version')"
      :description="
        s__(
          'AdminSettings|Emit this version alongside the schema version. Must be strictly greater than the schema version.',
        )
      "
      label-for="logging-field-dual-emit-target"
      label-class="label-bold"
    >
      <gl-alert
        variant="warning"
        :dismissible="false"
        class="gl-mb-3"
        data-testid="dual-emit-warning"
      >
        {{
          s__(
            'AdminSettings|Enabling dual-emit can significantly increase logging costs. Every dual-emitted field is written twice on each request, which roughly doubles log volume for affected fields. Use only as long as needed to validate a schema migration, then disable.',
          )
        }}
      </gl-alert>
      <gl-form-select
        id="logging-field-dual-emit-target"
        v-model="dualEmitTarget"
        :name="dualEmitFieldName"
        :options="dualEmitOptions"
        :disabled="isAtLatestVersion"
        data-testid="dual-emit-select"
      />
    </gl-form-group>

    <div
      v-if="showHelp"
      class="gl-border gl-mb-4 gl-mt-4 gl-rounded-base gl-bg-subtle gl-p-4"
      data-testid="field-changes-help"
    >
      <p class="gl-mb-3 gl-font-bold">{{ helpHeading }}</p>
      <gl-table-lite :items="helpChanges" :fields="helpFields">
        <template #cell(deprecated_fields)="{ item }">
          {{ deprecatedFieldsText(item.deprecated_fields) }}
        </template>
      </gl-table-lite>
      <p v-if="helpNote" class="gl-mb-0 gl-mt-3 gl-text-subtle">{{ helpNote }}</p>
    </div>
  </div>
</template>
