<script>
import { GlModal, GlSprintf } from '@gitlab/ui';
import { __ } from '~/locale';
import HelpPageLink from '~/vue_shared/components/help_page_link/help_page_link.vue';

export default {
  name: 'GroupListItemPreventDeleteModal',
  components: {
    GlModal,
    GlSprintf,
    HelpPageLink,
  },
  props: {
    visible: {
      type: Boolean,
      required: true,
    },
    modalId: {
      type: String,
      required: true,
    },
  },
  emits: ['change'],
  CANCEL_PROPS: {
    text: __('Cancel'),
  },
};
</script>
<template>
  <gl-modal
    :visible="visible"
    :modal-id="modalId"
    :data-testid="modalId"
    :title="__('Group can\'t be be deleted')"
    size="sm"
    :action-cancel="$options.CANCEL_PROPS"
    @change="$emit('change', $event)"
  >
    <gl-sprintf
      :message="
        __(
          'This group can\'t be deleted because it is linked to a subscription. To delete this group, %{linkStart}link the subscription%{linkEnd} with a different group.',
        )
      "
    >
      <template #link="{ content }">
        <help-page-link
          href="subscriptions/manage_subscription"
          anchor="link-subscription-to-a-group"
          >{{ content }}</help-page-link
        >
      </template>
    </gl-sprintf>
  </gl-modal>
</template>
