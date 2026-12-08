<script>
import { GlModal } from '@gitlab/ui';
import { uniqueId } from 'lodash-es';
import { s__, __, sprintf } from '~/locale';
import { RESOURCE_TYPES } from '~/groups_projects/constants';
import { renderLeaveSuccessToast as renderGroupLeaveSuccessToast } from '~/vue_shared/components/groups_list/utils';
import { renderLeaveSuccessToast as renderProjectLeaveSuccessToast } from '~/vue_shared/components/projects_list/utils';
import { createAlert } from '~/alert';
import { deleteGroupMember } from '~/api/groups_api';
import { deleteProjectMember } from '~/api/projects_api';

export default {
  name: 'GroupsProjectsLeaveModal',
  resourceStrings: {
    [RESOURCE_TYPES.GROUP]: {
      title: s__('GroupsTree|Are you sure you want to leave "%{name}"?'),
      primaryButtonText: s__('GroupsTree|Leave group'),
      bodyIntro: s__('GroupsTree|When you leave this group:'),
      consequences: [
        s__('GroupsTree|You lose access to all projects within this group.'),
        s__(
          'GroupsTree|Your assigned issues and merge requests remain, but you cannot view or modify them.',
        ),
        s__('GroupsTree|You need an invitation to rejoin.'),
      ],
      errorMessage: s__(
        'GroupsTree|An error occurred while leaving the group. Please refresh the page to try again.',
      ),
    },
    [RESOURCE_TYPES.PROJECT]: {
      title: s__('Projects|Are you sure you want to leave "%{name}"?'),
      primaryButtonText: s__('Projects|Leave project'),
      bodyIntro: s__('Projects|When you leave this project:'),
      consequences: [
        s__('Projects|You are no longer a project member and cannot contribute.'),
        s__('Projects|All the issues and merge requests that were assigned to you are unassigned.'),
      ],
      errorMessage: s__(
        'Projects|An error occurred while leaving the project. Please refresh the page to try again.',
      ),
    },
  },
  components: {
    GlModal,
  },
  model: {
    prop: 'visible',
    event: 'change',
  },
  props: {
    visible: {
      type: Boolean,
      required: false,
      default: false,
    },
    resourceType: {
      type: String,
      required: true,
      validator: (value) => Object.values(RESOURCE_TYPES).includes(value),
    },
    resource: {
      type: Object,
      required: true,
    },
  },
  emits: ['change', 'success'],
  data() {
    return {
      modalId: uniqueId('leave-modal-'),
      isLoading: false,
    };
  },
  modal: {
    actionCancel: { text: __('Cancel') },
  },
  computed: {
    i18n() {
      return this.$options.resourceStrings[this.resourceType];
    },
    isGroup() {
      return this.resourceType === RESOURCE_TYPES.GROUP;
    },
    title() {
      return sprintf(this.i18n.title, {
        name: this.isGroup ? this.resource.fullName : this.resource.nameWithNamespace,
      });
    },
    actionPrimary() {
      return {
        text: this.i18n.primaryButtonText,
        attributes: {
          variant: 'danger',
          loading: this.isLoading,
        },
      };
    },
  },
  methods: {
    deleteMember() {
      return this.isGroup
        ? deleteGroupMember(this.resource.id, gon.current_user_id)
        : deleteProjectMember(this.resource.id, gon.current_user_id);
    },
    renderSuccessToast() {
      if (this.isGroup) {
        renderGroupLeaveSuccessToast(this.resource);
      } else {
        renderProjectLeaveSuccessToast(this.resource);
      }
    },
    async handlePrimary() {
      this.isLoading = true;

      try {
        await this.deleteMember();
        this.$emit('success');
        this.renderSuccessToast();
      } catch (error) {
        createAlert({
          message: this.i18n.errorMessage,
          error,
          captureError: true,
        });
      } finally {
        this.isLoading = false;
      }
    },
  },
};
</script>

<template>
  <gl-modal
    v-bind="$options.modal"
    :modal-id="modalId"
    :visible="visible"
    :title="title"
    :action-primary="actionPrimary"
    @primary.prevent="handlePrimary"
    @change="$emit('change', $event)"
  >
    <p>{{ i18n.bodyIntro }}</p>
    <ul>
      <li v-for="consequence in i18n.consequences" :key="consequence">
        {{ consequence }}
      </li>
    </ul>
  </gl-modal>
</template>
