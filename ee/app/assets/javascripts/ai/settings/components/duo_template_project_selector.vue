<script>
import { GlFormGroup, GlLink, GlSprintf } from '@gitlab/ui';
import { helpPagePath } from '~/helpers/help_page_helper';
import { s__ } from '~/locale';
import ProjectSelect from '~/vue_shared/components/entity_select/project_select.vue';

export default {
  name: 'DuoTemplateProjectSelector',
  components: {
    GlFormGroup,
    GlLink,
    GlSprintf,
    ProjectSelect,
  },
  inject: {
    templateProjectGroupId: { default: null },
    isGroupSettings: { default: false },
  },
  props: {
    selectedProject: {
      type: Object,
      required: false,
      default: null,
    },
    // Renders the heading at the level the redesigned group settings use.
    sectioned: {
      type: Boolean,
      required: false,
      default: false,
    },
    sectionedHeadingTag: {
      type: String,
      required: false,
      default: 'h3',
      validator: (value) => ['h3', 'h4', 'h5'].includes(value),
    },
  },
  emits: ['project-changed'],
  computed: {
    initialSelection() {
      if (!this.selectedProject) return null;

      return {
        value: String(this.selectedProject.id),
        text: this.selectedProject.nameWithNamespace || this.selectedProject.name,
      };
    },
    sectionDescription() {
      return this.isGroupSettings
        ? s__(
            'Duo|GitLab Duo reads exclusion rules and custom instructions from the source project and applies them to code reviews across the group. For more information, see %{linkStart}custom review instructions%{linkEnd}.',
          )
        : s__(
            'Duo|GitLab Duo reads exclusion rules and custom instructions from the source project and applies them to code reviews across the instance. For more information, see %{linkStart}custom review instructions%{linkEnd}.',
          );
    },
  },
  methods: {
    onProjectSelected(item) {
      if (!item?.value) {
        this.$emit('project-changed', null);
        return;
      }

      // EntitySelector's watch fires with `initialSelectedItem` ({ value, text } only) as a
      // side effect when the user clicks reset - before the explicit @input({}) from onReset.
      // Real search results always include full API fields like `name`. Skip incomplete items
      // and let the subsequent @input({}) handle the clear.
      // Check `with incomplete items` in tests.
      if (!item.name && !item.name_with_namespace) return;

      this.$emit('project-changed', {
        id: parseInt(item.value, 10),
        name: item.name,
        nameWithNamespace: item.name_with_namespace,
        fullPath: item.full_path,
        avatarUrl: item.avatar_url,
      });
    },
  },
  docsPath: helpPagePath('user/duo_agent_platform/customize/review_instructions'),
};
</script>
<template>
  <div class="gl-mt-6">
    <gl-form-group class="gl-mb-0">
      <component
        :is="sectioned ? sectionedHeadingTag : 'h2'"
        :class="sectioned ? 'gl-heading-5 gl-mb-2' : 'gl-heading-3 gl-mb-2'"
        data-testid="template-project-section-title"
      >
        {{ s__('Duo|Customize code review') }}
      </component>

      <p class="gl-text-subtle">
        <gl-sprintf :message="sectionDescription">
          <template #link="{ content }">
            <gl-link :href="$options.docsPath" target="_blank">{{ content }}</gl-link>
          </template>
        </gl-sprintf>
      </p>

      <project-select
        :initial-selection="initialSelection"
        :group-id="templateProjectGroupId"
        include-subgroups
        :label="s__('Duo|Source project')"
        :empty-text="s__('Duo|Select a project')"
        class="gl-mb-0 gl-mt-3"
        input-name="duo_template_project_id"
        input-id="duo_template_project_id"
        @input="onProjectSelected"
      />
    </gl-form-group>
  </div>
</template>
