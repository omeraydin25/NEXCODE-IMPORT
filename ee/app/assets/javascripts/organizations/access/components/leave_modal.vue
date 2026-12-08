<script>
import { GlAlert, GlModal } from '@gitlab/ui';
import { __, s__, sprintf } from '~/locale';
import revokeRole from '../graphql/mutations/revoke_role.mutation.graphql';

export default {
  name: 'OrganizationAccessLeaveModal',
  components: { GlAlert, GlModal },
  props: {
    resource: {
      type: Object,
      required: true,
    },
    // UUID of the Artifact Registry namespace the user's role is on.
    resourceId: {
      type: String,
      required: true,
    },
    member: {
      type: Object,
      required: false,
      default: null,
    },
  },
  emits: ['close', 'leave'],
  data() {
    return {
      isLeaving: false,
      errorMessage: null,
    };
  },
  computed: {
    title() {
      return sprintf(s__('Members|Leave "%{source}"'), { source: this.resource.label });
    },
    body() {
      return sprintf(s__('Members|Are you sure you want to leave "%{source}"?'), {
        source: this.resource.label,
      });
    },
    actionPrimary() {
      return {
        text: __('Leave'),
        attributes: { variant: 'danger', loading: this.isLeaving },
      };
    },
    actionCancel() {
      return { text: __('Cancel'), attributes: { disabled: this.isLeaving } };
    },
  },
  watch: {
    member() {
      this.errorMessage = null;
    },
  },
  methods: {
    async onPrimary(event) {
      // Stay open until the revoke succeeds, so an error can be shown here.
      event.preventDefault();
      if (this.isLeaving) return;
      this.isLeaving = true;
      this.errorMessage = null;

      const { member } = this;

      try {
        const { data } = await this.$apollo.mutate({
          mutation: revokeRole,
          variables: { assigneeId: member.assignee.id, resourceId: this.resourceId },
        });
        const [error] = data?.artifactRegistryRoleRevoke?.errors ?? [];

        if (error) {
          this.errorMessage = error;
          return;
        }

        this.$emit('leave', { member });
      } catch {
        this.errorMessage = s__('OrganizationAccess|You could not leave. Try again.');
      } finally {
        this.isLeaving = false;
      }
    },
    // Closing mid-request would hide an error from a revoke that may still fail.
    onHide(event) {
      if (this.isLeaving) event.preventDefault();
    },
  },
  modalId: 'organization-access-leave-modal',
};
</script>

<template>
  <gl-modal
    :modal-id="$options.modalId"
    :visible="Boolean(member)"
    :title="title"
    :action-primary="actionPrimary"
    :action-cancel="actionCancel"
    @primary="onPrimary"
    @hide="onHide"
    @hidden="$emit('close')"
  >
    <gl-alert
      v-if="errorMessage"
      variant="danger"
      :dismissible="false"
      class="gl-mb-5"
      data-testid="leave-error"
    >
      {{ errorMessage }}
    </gl-alert>
    <p class="gl-mb-0">{{ body }}</p>
  </gl-modal>
</template>
