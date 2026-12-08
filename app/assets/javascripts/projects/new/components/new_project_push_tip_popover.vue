<script>
import { GlPopover, GlFormInputGroup } from '@gitlab/ui';
import ClipboardButton from '~/vue_shared/components/clipboard_button.vue';
import { helpPagePath } from '~/helpers/help_page_helper';

export default {
  name: 'NewProjectPushTipPopover',
  components: {
    GlPopover,
    GlFormInputGroup,
    ClipboardButton,
  },
  inject: ['pushToCreateProjectCommand'],
  props: {
    target: {
      type: [Function, HTMLElement],
      required: true,
    },
  },
  helpPath: helpPagePath('topics/git/project.md'),
};
</script>
<template>
  <gl-popover
    :target="target"
    :title="__('Push to create a project')"
    triggers="click blur"
    placement="top"
  >
    <p>
      <label for="push-to-create-tip" class="gl-font-normal">
        {{ __('Private projects can be created in your personal namespace with:') }}
      </label>
    </p>
    <p>
      <gl-form-input-group
        id="push-to-create-tip"
        :value="pushToCreateProjectCommand"
        readonly
        select-on-click
        :aria-label="__('Push project from command line')"
      >
        <template #append>
          <clipboard-button
            :text="pushToCreateProjectCommand"
            :title="__('Copy command')"
            tooltip-placement="right"
          />
        </template>
      </gl-form-input-group>
    </p>
    <p>
      <a :href="$options.helpPath" class="gl-text-sm" target="_blank">{{
        __('What does this command do?')
      }}</a>
    </p>
  </gl-popover>
</template>
