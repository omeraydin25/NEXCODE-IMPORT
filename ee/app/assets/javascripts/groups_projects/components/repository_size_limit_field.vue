<script>
import { GlFormGroup, GlFormInput, GlSprintf } from '@gitlab/ui';
import { __ } from '~/locale';
import HelpPageLink from '~/vue_shared/components/help_page_link/help_page_link.vue';
import { FIELD_NAME_PREFIXES, RESOURCE_TYPES } from '~/groups_projects/constants';

export default {
  name: 'RepositorySizeLimitField',
  components: {
    GlFormGroup,
    GlFormInput,
    GlSprintf,
    HelpPageLink,
  },
  props: {
    // Rails param namespace of the surrounding form, e.g. `project` or `group`.
    fieldNamePrefix: {
      type: String,
      required: true,
      validator: (value) => FIELD_NAME_PREFIXES.includes(value),
    },
    value: {
      type: [Number, String],
      required: false,
      default: null,
    },
    lfsEnabled: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  emits: ['input'],
  computed: {
    inputId() {
      return `${this.fieldNamePrefix}_repository_size_limit`;
    },
    inputName() {
      return `${this.fieldNamePrefix}[repository_size_limit]`;
    },
    helpText() {
      if (this.fieldNamePrefix === RESOURCE_TYPES.GROUP) {
        return this.lfsEnabled
          ? __(
              'Max size for repositories within this group, including LFS files. %{linkStart}Learn more%{linkEnd}.',
            )
          : __('Max size for repositories within this group. %{linkStart}Learn more%{linkEnd}.');
      }

      return this.lfsEnabled
        ? __(
            "Max size of this project's repository, including LFS files. %{linkStart}Learn more%{linkEnd}.",
          )
        : __("Max size of this project's repository. %{linkStart}Learn more%{linkEnd}.");
    },
  },
};
</script>

<template>
  <gl-form-group
    :label="__('Repository size limit (MiB)')"
    :label-for="inputId"
    class="gl-col-md-9"
  >
    <gl-form-input
      :id="inputId"
      :value="value"
      type="number"
      :name="inputName"
      :min="0"
      data-testid="repository-size-limit-field"
      @input="$emit('input', $event)"
    />
    <template #description>
      <gl-sprintf :message="helpText">
        <template #link="{ content }">
          <help-page-link
            href="administration/settings/account_and_limit_settings"
            anchor="repository-size-limit"
            >{{ content }}</help-page-link
          >
        </template>
      </gl-sprintf>
    </template>
  </gl-form-group>
</template>
