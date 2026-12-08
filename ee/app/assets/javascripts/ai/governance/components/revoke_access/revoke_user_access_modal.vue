<script>
import { GlFormCheckbox, GlFormGroup, GlFormTextarea, GlModal, GlSprintf } from '@gitlab/ui';
import { uniqueId } from 'lodash-es';
import { __, s__, sprintf } from '~/locale';
import showGlobalToast from '~/vue_shared/plugins/global_toast';
import {
  CREDENTIAL_TYPE_ALL,
  CREDENTIAL_TYPE_OAUTH_TOKEN,
  CREDENTIAL_TYPE_PERSONAL_ACCESS_TOKEN,
  CREDENTIAL_TYPE_SSH_KEY,
  REASON_MAX_LENGTH,
} from './constants';

export default {
  name: 'RevokeUserAccessModal',
  components: {
    GlFormCheckbox,
    GlFormGroup,
    GlFormTextarea,
    GlModal,
    GlSprintf,
  },
  props: {
    session: {
      type: Object,
      required: true,
    },
    visible: {
      type: Boolean,
      required: true,
    },
  },
  emits: ['hide', 'hidden'],
  data() {
    return {
      selected: [],
      reason: '',
      showSelectionError: false,
      // A page can hold more than one of these dialogs, such as one for a list row and one for the open session.
      modalId: uniqueId('ai-governance-revoke-user-access-modal-'),
      reasonId: uniqueId('ai-governance-revoke-user-access-reason-'),
    };
  },
  computed: {
    userName() {
      return this.session.triggeredBy?.name || this.session.triggeredBy?.username || '';
    },
    // GlModal renders the title as text, so the name must not be HTML-escaped.
    title() {
      return sprintf(
        s__('AiGovernance|Revoke user access for %{user}?'),
        { user: this.userName },
        false,
      );
    },
    credentialTypeOptions() {
      return [
        { value: CREDENTIAL_TYPE_OAUTH_TOKEN, text: s__('AiGovernance|OAuth tokens') },
        {
          value: CREDENTIAL_TYPE_PERSONAL_ACCESS_TOKEN,
          text: s__('AiGovernance|Personal access tokens'),
        },
        { value: CREDENTIAL_TYPE_SSH_KEY, text: s__('AiGovernance|SSH keys') },
        {
          value: CREDENTIAL_TYPE_ALL,
          text: s__('AiGovernance|All credentials'),
          help: s__('AiGovernance|OAuth tokens, personal access tokens, and SSH keys.'),
        },
      ];
    },
    actionPrimary() {
      return {
        text: s__('AiGovernance|Revoke user access'),
        attributes: { variant: 'danger' },
      };
    },
    actionCancel() {
      return { text: __('Cancel') };
    },
    reasonTooLong() {
      return this.reason.length > REASON_MAX_LENGTH;
    },
  },
  watch: {
    visible(visible) {
      if (visible) {
        this.selected = [];
        this.reason = '';
        this.showSelectionError = false;
      }
    },
  },
  methods: {
    isSelected(type) {
      return this.selected.includes(type);
    },
    // All is exclusive: checking it clears the others, and checking any other clears it.
    toggle(type, checked) {
      this.showSelectionError = false;

      const others = this.selected.filter((selectedType) => selectedType !== type);

      if (!checked) {
        this.selected = others;
      } else if (type === CREDENTIAL_TYPE_ALL) {
        this.selected = [CREDENTIAL_TYPE_ALL];
      } else {
        this.selected = [
          ...others.filter((selectedType) => selectedType !== CREDENTIAL_TYPE_ALL),
          type,
        ];
      }
    },
    // Nothing is revoked yet: this only reports success, until the mutation from
    // https://gitlab.com/gitlab-org/gitlab/-/merge_requests/274404 is called here.
    confirm() {
      if (this.selected.length === 0) {
        this.showSelectionError = true;
        return;
      }

      // Focus makes a screen reader say why nothing happened: the field is invalid and over its limit.
      if (this.reasonTooLong) {
        this.$refs.reason.focus();
        return;
      }

      showGlobalToast(
        sprintf(s__('AiGovernance|Revoke started for %{user}.'), { user: this.userName }, false),
      );
      this.$emit('hide');
    },
    handleChange(visible) {
      if (!visible) {
        this.$emit('hide');
      }
    },
  },
  REASON_MAX_LENGTH,
};
</script>

<template>
  <gl-modal
    :modal-id="modalId"
    :visible="visible"
    :title="title"
    :action-primary="actionPrimary"
    :action-cancel="actionCancel"
    data-testid="revoke-user-access-modal"
    @primary.prevent="confirm"
    @change="handleChange"
    @hidden="$emit('hidden')"
  >
    <p>
      <gl-sprintf
        :message="
          s__(
            'AiGovernance|This revokes the credentials of %{user} in every top-level group, not only in this group or for the agent in this session.',
          )
        "
      >
        <template #user>
          <strong>{{ userName }}</strong>
        </template>
      </gl-sprintf>
    </p>
    <ul>
      <li>
        {{
          s__(
            'AiGovernance|You cannot undo this action. The user can create new credentials afterwards.',
          )
        }}
      </li>
      <li>{{ s__('AiGovernance|The user can still sign in to GitLab.') }}</li>
    </ul>

    <gl-form-group
      :label="s__('AiGovernance|Credentials to revoke')"
      :state="showSelectionError ? false : null"
      :invalid-feedback="s__('AiGovernance|Select at least one type of credential.')"
      data-testid="revoke-user-access-credential-types"
    >
      <template #default="{ ariaDescribedby }">
        <gl-form-checkbox
          v-for="option in credentialTypeOptions"
          :key="option.value"
          :checked="isSelected(option.value)"
          :aria-describedby="ariaDescribedby"
          :data-testid="`credential-type-${option.value}`"
          @change="toggle(option.value, $event)"
        >
          {{ option.text }}
          <template v-if="option.help" #help>{{ option.help }}</template>
        </gl-form-checkbox>
      </template>
    </gl-form-group>

    <gl-form-group
      :label="s__('AiGovernance|Reason')"
      :label-for="reasonId"
      optional
      :optional-text="__('(optional)')"
      :description="s__('AiGovernance|Saved in the audit event. Not sent to the user.')"
      class="gl-mb-0"
    >
      <gl-form-textarea
        :id="reasonId"
        ref="reason"
        v-model="reason"
        :state="reasonTooLong ? false : null"
        :character-count-limit="$options.REASON_MAX_LENGTH"
        :no-resize="false"
        data-testid="revoke-user-access-reason"
      >
        <template #remaining-character-count-text="{ count }">
          {{ n__('%d character remaining.', '%d characters remaining.', count) }}
        </template>
        <template #character-count-over-limit-text="{ count }">
          {{ n__('%d character over limit.', '%d characters over limit.', count) }}
        </template>
      </gl-form-textarea>
    </gl-form-group>
  </gl-modal>
</template>
