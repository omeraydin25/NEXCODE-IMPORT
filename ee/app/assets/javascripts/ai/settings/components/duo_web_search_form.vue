<script>
import { GlFormCheckbox, GlFormGroup, GlLink, GlSprintf, GlTooltipDirective } from '@gitlab/ui';
import { helpPagePath } from '~/helpers/help_page_helper';
import { s__ } from '~/locale';
import DomainListCard from './domain_list_card.vue';

export default {
  name: 'DuoWebSearchForm',
  components: {
    DomainListCard,
    GlFormCheckbox,
    GlFormGroup,
    GlLink,
    GlSprintf,
  },
  directives: {
    tooltip: GlTooltipDirective,
  },
  webSearchHelpPath: helpPagePath('user/gitlab_duo_chat/agentic_chat', {
    anchor: 'allow-web-search-for-a-group',
  }),
  instanceWebSearchHelpPath: helpPagePath('user/gitlab_duo_chat/agentic_chat', {
    anchor: 'allow-web-search-for-an-instance',
  }),
  props: {
    webSearchEnabled: {
      type: Boolean,
      required: true,
    },
    disabledCheckbox: {
      type: Boolean,
      required: false,
      default: false,
    },
    instanceLevel: {
      type: Boolean,
      required: false,
      default: false,
    },
    groupFullPath: {
      type: String,
      required: false,
      default: null,
    },
  },
  emits: ['change'],
  computed: {
    helpText() {
      return this.instanceLevel
        ? s__(
            'DuoWorkflowSettings|Make web search available in GitLab Duo Chat for all groups and projects on this instance. Users can then turn it on in a conversation. %{linkStart}Learn more about web search%{linkEnd}.',
          )
        : s__(
            'DuoWorkflowSettings|Make web search available in GitLab Duo Chat for this group and its subgroups and projects. Users can then turn it on in a conversation. %{linkStart}Learn more about web search%{linkEnd}.',
          );
    },
    helpPath() {
      return this.instanceLevel
        ? this.$options.instanceWebSearchHelpPath
        : this.$options.webSearchHelpPath;
    },
  },
  methods: {
    checkboxChanged(value) {
      this.$emit('change', value);
    },
  },
};
</script>
<template>
  <gl-form-group :label="s__('DuoWorkflowSettings|Web search')">
    <gl-form-checkbox
      :checked="webSearchEnabled"
      :disabled="disabledCheckbox"
      data-testid="web-search-enabled-checkbox"
      @change="checkboxChanged"
    >
      <span
        v-tooltip="
          disabledCheckbox
            ? s__('AiPowered|This setting only applies when GitLab Duo is available.')
            : ''
        "
        >{{ s__('DuoWorkflowSettings|Allow web search') }}</span
      >
      <template #help>
        <gl-sprintf :message="helpText">
          <template #link="{ content }">
            <gl-link :href="helpPath" target="_blank">{{ content }}</gl-link>
          </template>
        </gl-sprintf>
      </template>
    </gl-form-checkbox>
    <p class="gl-mb-3 gl-mt-5 gl-text-subtle">
      {{
        s__(
          "DuoWorkflowSettings|GitLab Duo won't search or read these websites when web search is on. Subdomains are included. You can add up to 100 domains.",
        )
      }}
    </p>
    <domain-list-card
      domain-type="WEB_SEARCH_DENIED"
      :title="s__('DuoWorkflowSettings|Blocked websites')"
      :empty-state-text="s__('DuoWorkflowSettings|No blocked websites.')"
      :error-text="s__('DuoWorkflowSettings|Failed to load blocked websites.')"
      :group-full-path="groupFullPath"
      data-testid="web-search-denylist-card"
    />
  </gl-form-group>
</template>
