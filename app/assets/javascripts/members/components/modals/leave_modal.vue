<script>
import { GlModal, GlForm, GlSprintf } from '@gitlab/ui';
// eslint-disable-next-line no-restricted-imports
import { mapState } from 'vuex';
import csrf from '~/lib/utils/csrf';
import { __, s__, sprintf } from '~/locale';
import UserDeletionObstaclesList from '~/vue_shared/components/user_deletion_obstacles/user_deletion_obstacles_list.vue';
import { parseUserDeletionObstacles } from '~/vue_shared/components/user_deletion_obstacles/utils';
import {
  LEAVE_MODAL_ID,
  MEMBER_MODEL_TYPE_GROUP_MEMBER,
  MEMBER_MODEL_TYPE_PROJECT_MEMBER,
} from '../../constants';

export default {
  name: 'LeaveModal',
  actionCancel: {
    text: __('Cancel'),
  },
  csrf,
  modalId: LEAVE_MODAL_ID,
  components: { GlModal, GlForm, GlSprintf, UserDeletionObstaclesList },
  inject: ['namespace'],
  props: {
    member: {
      type: Object,
      required: true,
    },
    permissions: {
      type: Object,
      required: true,
    },
  },
  computed: {
    ...mapState({
      memberPath(state) {
        return state[this.namespace].memberPath;
      },
    }),
    leavePath() {
      return this.memberPath.replace(/:id$/, 'leave');
    },
    modalTitle() {
      return sprintf(
        this.permissions.canRemoveBlockedByLastOwner
          ? s__('Members|Cannot leave "%{source}"')
          : s__('Members|Leave "%{source}"'),
        { source: this.member.source.fullName },
      );
    },
    preventedModalBody() {
      if (this.member.type === MEMBER_MODEL_TYPE_PROJECT_MEMBER) {
        return s__('Members|You cannot remove yourself from a personal project.');
      }

      if (this.member.type === MEMBER_MODEL_TYPE_GROUP_MEMBER) {
        return s__(
          'Members|Groups require a human Owner. Assign another human user as Owner to leave.',
        );
      }

      return null;
    },
    actionPrimary() {
      if (this.permissions.canRemoveBlockedByLastOwner) {
        return null;
      }

      return {
        text: __('Leave'),
        attributes: {
          variant: 'danger',
        },
      };
    },
    obstacles() {
      return parseUserDeletionObstacles(this.member.user);
    },
    hasObstaclesToUserDeletion() {
      return this.obstacles?.length;
    },
  },
  methods: {
    handlePrimary() {
      this.$refs.form.$el.submit();
    },
  },
};
</script>

<template>
  <gl-modal
    v-bind="$attrs"
    :modal-id="$options.modalId"
    :title="modalTitle"
    :action-primary="actionPrimary"
    :action-cancel="$options.actionCancel"
    @primary="handlePrimary"
  >
    <gl-form ref="form" :action="leavePath" method="post">
      <p>
        <template v-if="permissions.canRemoveBlockedByLastOwner">{{ preventedModalBody }}</template>
        <gl-sprintf
          v-else
          :message="s__('Members|Are you sure you want to leave &quot;%{source}&quot;?')"
        >
          <template #source>{{ member.source.fullName }}</template>
        </gl-sprintf>
      </p>

      <user-deletion-obstacles-list
        v-if="hasObstaclesToUserDeletion"
        :obstacles="obstacles"
        :is-current-user="true"
      />

      <input type="hidden" name="_method" value="delete" />
      <input :value="$options.csrf.token" type="hidden" name="authenticity_token" />
    </gl-form>
  </gl-modal>
</template>
