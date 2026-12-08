<script>
import { GlButton, GlFormGroup, GlFormInput, GlModal, GlSprintf } from '@gitlab/ui';
import csrf from '~/lib/utils/csrf';
import { s__ } from '~/locale';
import eventHub from '../event_hub';

export default {
  name: 'DeleteBranchModal',
  csrf,
  components: {
    GlModal,
    GlButton,
    GlFormGroup,
    GlFormInput,
    GlSprintf,
  },
  data() {
    return {
      isProtectedBranch: false,
      branchName: '',
      defaultBranchName: '',
      deletePath: '',
      merged: false,
      enteredBranchName: '',
      modalId: 'delete-branch-modal',
    };
  },
  computed: {
    title() {
      return this.isProtectedBranch
        ? s__('Branches|Delete protected branch?')
        : s__('Branches|Delete branch?');
    },
    modalMessage() {
      return this.isProtectedBranch
        ? s__(
            "Branches|You're about to permanently delete the protected branch %{branchName}. This cannot be undone.",
          )
        : s__(
            "Branches|You're about to permanently delete the branch %{branchName}. This cannot be undone.",
          );
    },
    buttonText() {
      return this.isProtectedBranch
        ? s__('Branches|Delete protected branch')
        : s__('Branches|Delete branch');
    },
    branchNameConfirmed() {
      return this.enteredBranchName === this.branchName;
    },
    deleteButtonDisabled() {
      return this.isProtectedBranch && !this.branchNameConfirmed;
    },
  },
  mounted() {
    eventHub.$on('open-modal', this.openModal);
  },
  unmounted() {
    eventHub.$off('open-modal', this.openModal);
  },
  methods: {
    openModal({ isProtectedBranch, branchName, defaultBranchName, deletePath, merged }) {
      this.isProtectedBranch = isProtectedBranch;
      this.branchName = branchName;
      this.defaultBranchName = defaultBranchName;
      this.deletePath = deletePath;
      this.merged = merged;
      this.enteredBranchName = '';

      this.$refs.modal.show();
    },
    submitForm() {
      if (!this.deleteButtonDisabled) {
        this.$refs.form.submit();
      }
    },
    closeModal() {
      this.$refs.modal.hide();
    },
  },
};
</script>

<template>
  <gl-modal ref="modal" size="sm" :modal-id="modalId" :title="title">
    <div data-testid="modal-message">
      <p>
        <gl-sprintf :message="modalMessage">
          <template #branchName>
            <strong>
              <code class="gl-whitespace-pre-wrap">{{ branchName }}</code>
            </strong>
          </template>
        </gl-sprintf>
      </p>
      <p v-if="!merged" class="gl-text-danger">
        <gl-sprintf
          :message="
            s__(
              `Branches|This branch hasn't been merged into %{defaultBranchName}. To avoid data loss, consider merging this branch before deleting it.`,
            )
          "
        >
          <template #defaultBranchName>
            <code class="gl-whitespace-pre-wrap">{{ defaultBranchName }}</code>
          </template>
        </gl-sprintf>
      </p>
    </div>

    <form ref="form" :action="deletePath" method="post" @submit.prevent="submitForm">
      <gl-form-group v-if="isProtectedBranch" label-for="delete-branch-input">
        <template #label>
          <gl-sprintf :message="__('Enter the following to confirm: %{phrase}')">
            <template #phrase>
              <code class="gl-whitespace-pre-wrap">{{ branchName }}</code>
            </template>
          </gl-sprintf>
        </template>
        <gl-form-input
          id="delete-branch-input"
          v-model="enteredBranchName"
          name="delete_branch_input"
          type="text"
          autocomplete="off"
        />
      </gl-form-group>

      <input ref="method" type="hidden" name="_method" value="delete" />
      <input :value="$options.csrf.token" type="hidden" name="authenticity_token" />
    </form>

    <template #modal-footer>
      <div class="gl-m-0 gl-flex gl-flex-row gl-flex-wrap gl-justify-end">
        <gl-button data-testid="delete-branch-cancel-button" @click="closeModal">
          {{ __('Cancel') }}
        </gl-button>
        <div class="gl-mr-3"></div>
        <gl-button
          ref="deleteBranchButton"
          :disabled="deleteButtonDisabled"
          variant="danger"
          data-testid="delete-branch-confirmation-button"
          @click="submitForm"
          >{{ buttonText }}</gl-button
        >
      </div>
    </template>
  </gl-modal>
</template>
