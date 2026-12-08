<script>
import { GlButton, GlModal } from '@gitlab/ui';
import { uniqueId } from 'lodash-es';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import toast from '~/vue_shared/plugins/global_toast';
import { __, s__ } from '~/locale';
import { SOFTWARE_FACTORY_STATE_SENDABLE } from 'ee/work_items/constants';
import { workItemSoftwareFactoryQueryOptions } from 'ee/work_items/graphql/software_factory_query';
import workItemSendToSoftwareFactoryMutation from 'ee/work_items/graphql/work_item_send_to_software_factory.mutation.graphql';

export default {
  name: 'WorkItemSendToSoftwareFactory',
  components: {
    GlButton,
    GlModal,
  },
  props: {
    workItemId: {
      type: String,
      required: true,
    },
  },
  emits: ['error'],
  data() {
    return {
      softwareFactoryState: null,
      hasStateError: false,
      isModalVisible: false,
      isSending: false,
      modalId: uniqueId('work-item-send-to-software-factory-modal-'),
    };
  },
  apollo: {
    softwareFactoryState: {
      ...workItemSoftwareFactoryQueryOptions,
      // After an error, vue-apollo subscribes again and delivers the cached state, so a flag
      // keeps the button hidden.
      error(error) {
        this.hasStateError = true;
        Sentry.captureException(error);
      },
    },
  },
  computed: {
    canSend() {
      return !this.hasStateError && this.softwareFactoryState === SOFTWARE_FACTORY_STATE_SENDABLE;
    },
  },
  methods: {
    async send() {
      this.isSending = true;
      try {
        const { data } = await this.$apollo.mutate({
          mutation: workItemSendToSoftwareFactoryMutation,
          variables: { input: { id: this.workItemId } },
        });
        const { errors } = data.workItemSendToSoftwareFactory;
        if (errors.length) {
          this.$emit('error', errors.join('\n'));
          return;
        }

        // The button hides, so the toast tells screen reader users that the send worked.
        toast(s__('DapSoftwareFactory|Work item sent to the Software Factory.'));
        await this.refetchSoftwareFactory();
      } catch (error) {
        this.$emit(
          'error',
          s__(
            'DapSoftwareFactory|Could not send the work item to the Software Factory. Try again.',
          ),
        );
        Sentry.captureException(error);
      } finally {
        this.isSending = false;
      }
    },
    async refetchSoftwareFactory() {
      try {
        await this.$apollo.queries.softwareFactoryState.refetch();
      } catch {
        // The error hook of the query hides the button.
      }
    },
  },
  actionPrimary: {
    text: s__('DapSoftwareFactory|Send to Software Factory'),
    attributes: { variant: 'confirm' },
  },
  actionCancel: {
    text: __('Cancel'),
  },
};
</script>

<template>
  <template v-if="canSend">
    <gl-button
      :loading="isSending"
      size="small"
      data-testid="work-item-send-to-software-factory"
      @click="isModalVisible = true"
    >
      {{ s__('DapSoftwareFactory|Send to Software Factory') }}
    </gl-button>
    <gl-modal
      v-model="isModalVisible"
      :modal-id="modalId"
      :title="s__('DapSoftwareFactory|Send to Software Factory?')"
      :action-primary="$options.actionPrimary"
      :action-cancel="$options.actionCancel"
      size="sm"
      data-testid="work-item-send-to-software-factory-modal"
      @primary="send"
    >
      <p>{{ s__('DapSoftwareFactory|Before you send this work item, note:') }}</p>
      <ul class="gl-mb-0">
        <li>
          {{
            s__(
              'DapSoftwareFactory|You cannot undo this. The work item stays in the Software Factory.',
            )
          }}
        </li>
        <li>
          {{
            s__(
              'DapSoftwareFactory|You cannot stop the Software Factory. To stop work, cancel each session.',
            )
          }}
        </li>
        <li>
          {{
            s__(
              'DapSoftwareFactory|If the workplan of this work item is ready, GitLab Duo Developer starts work at once.',
            )
          }}
        </li>
      </ul>
    </gl-modal>
  </template>
</template>
