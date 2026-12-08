<script>
import { uniqueId } from 'lodash-es';
import { GlButton, GlModal, GlModalDirective, GlSprintf } from '@gitlab/ui';
import { __ } from '~/locale';
import csrf from '~/lib/utils/csrf';

export default {
  name: 'RemoveAvatar',
  components: {
    GlButton,
    GlModal,
    GlSprintf,
  },
  directives: {
    GlModal: GlModalDirective,
  },
  inject: ['path', 'name'],
  data() {
    return {
      modalId: uniqueId('remove-topic-avatar-'),
    };
  },
  methods: {
    deleteApplication() {
      this.$refs.deleteForm.submit();
    },
  },
  modal: {
    actionPrimary: {
      text: __('Remove'),
      attributes: {
        variant: 'danger',
      },
    },
    actionSecondary: {
      text: __('Cancel'),
      attributes: {
        variant: 'default',
      },
    },
  },
  csrf,
};
</script>
<template>
  <div>
    <gl-button v-gl-modal="modalId" variant="danger" category="secondary" class="gl-mt-2">{{
      __('Remove avatar')
    }}</gl-button>
    <gl-modal
      :title="__('Remove topic avatar')"
      :action-primary="$options.modal.actionPrimary"
      :action-secondary="$options.modal.actionSecondary"
      :modal-id="modalId"
      size="sm"
      @primary="deleteApplication"
      ><gl-sprintf :message="__('Topic avatar for %{name} will be removed. This cannot be undone.')"
        ><template #name>{{ name }}</template></gl-sprintf
      >
      <form ref="deleteForm" method="post" :action="path">
        <input type="hidden" name="_method" value="delete" />
        <input type="hidden" name="authenticity_token" :value="$options.csrf.token" />
      </form>
    </gl-modal>
  </div>
</template>
