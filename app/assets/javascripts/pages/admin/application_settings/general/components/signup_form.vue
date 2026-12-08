<script>
import { defineAsyncComponent } from 'vue';
import {
  GlButton,
  GlFormGroup,
  GlFormInput,
  GlFormRadio,
  GlFormRadioGroup,
  GlSprintf,
  GlLink,
} from '@gitlab/ui';
import csrf from '~/lib/utils/csrf';
import { s__, sprintf } from '~/locale';
import glLicensedFeaturesMixin from '~/vue_shared/mixins/gl_licensed_features_mixin';
import BeforeSubmitApproveUsersModal from './before_submit_approve_users_modal.vue';
import SignupCheckbox from './signup_checkbox.vue';

const DENYLIST_TYPE_RAW = 'raw';
const DENYLIST_TYPE_FILE = 'file';

export default {
  name: 'SignUpRestrictionsApp',
  csrf,
  DENYLIST_TYPE_RAW,
  DENYLIST_TYPE_FILE,
  components: {
    BeforeSubmitApproveUsersModal,
    GlButton,
    GlFormGroup,
    GlFormInput,
    GlFormRadio,
    GlFormRadioGroup,
    GlSprintf,
    GlLink,
    SignupCheckbox,
    SeatControlSection: defineAsyncComponent(
      () =>
        import('ee_component/pages/admin/application_settings/general/components/seat_control_section.vue'),
    ),
    PasswordComplexityCheckboxGroup: defineAsyncComponent(
      () =>
        import('ee_component/pages/admin/application_settings/general/components/password_complexity_checkbox_group.vue'),
    ),
  },
  mixins: [glLicensedFeaturesMixin()],
  provide() {
    return {
      /**
       * This enables different components to register their own pre-submission checks without conflicts (collected
       * in `beforeSubmitHooks` data prop). Additionally, the hook registration being injected (instead of passed as a prop),
       * allows all descendant to use it, avoiding useless props proxying. For instance,
       *
       * `SignUpRestrictionsApp` > `ApproveUsersModal` receives the hook registration function
       * `SignUpRestrictionsApp` > `SeatControlSection` > `UserCapOverLicensedUsersModal` receives the hook registration function
       *
       * See more at https://gitlab.com/gitlab-org/gitlab/-/issues/548052#why-a-beforesubmithook
       */
      addBeforeSubmitHook: this.addBeforeSubmitHook,
      beforeSubmitHookContexts: {
        [this.approveUsersModalId]: { shouldPreventSubmit: () => this.shouldShowUserApprovalModal },
      },
    };
  },
  inject: [
    'host',
    'settingsPath',
    'signupEnabled',
    'requireAdminApprovalAfterUserSignup',
    'emailConfirmationSetting',
    'minimumPasswordLength',
    'minimumPasswordLengthMin',
    'minimumPasswordLengthMax',
    'minimumPasswordLengthHelpLink',
    'domainAllowlistRaw',
    'domainDenylistEnabled',
    'denylistTypeRawSelected',
    'domainDenylistRaw',
    'emailRestrictionsEnabled',
    'supportedSyntaxLinkUrl',
    'emailRestrictions',
    'afterSignUpText',
    'pendingUserCount',
  ],
  data() {
    return {
      beforeSubmitHooks: [],
      canUsersBeAccidentallyApproved: false,
      form: {
        signupEnabled: this.signupEnabled,
        requireAdminApproval: this.requireAdminApprovalAfterUserSignup,
        emailConfirmationSetting: this.emailConfirmationSetting,
        minimumPasswordLength: this.minimumPasswordLength,
        minimumPasswordLengthMin: this.minimumPasswordLengthMin,
        minimumPasswordLengthMax: this.minimumPasswordLengthMax,
        minimumPasswordLengthHelpLink: this.minimumPasswordLengthHelpLink,
        domainAllowlistRaw: this.domainAllowlistRaw,
        domainDenylistEnabled: this.domainDenylistEnabled,
        denylistType: this.denylistTypeRawSelected
          ? this.$options.DENYLIST_TYPE_RAW
          : this.$options.DENYLIST_TYPE_FILE,
        domainDenylistRaw: this.domainDenylistRaw,
        emailRestrictionsEnabled: this.emailRestrictionsEnabled,
        supportedSyntaxLinkUrl: this.supportedSyntaxLinkUrl,
        emailRestrictions: this.emailRestrictions,
        afterSignUpText: this.afterSignUpText,
        shouldProceedWithAutoApproval: false,
      },
    };
  },
  computed: {
    approveUsersModalId() {
      return 'before-submit-approve-users-modal';
    },
    shouldShowUserApprovalModal() {
      if (!this.hasPendingUsers) return false;
      if (this.hasSignupApprovalBeenToggledOff) return true;
      return this.canUsersBeAccidentallyApproved;
    },
    hasPendingUsers() {
      return this.pendingUserCount > 0;
    },
    hasSignupApprovalBeenToggledOff() {
      return this.requireAdminApprovalAfterUserSignup && !this.form.requireAdminApproval;
    },
    signupEnabledHelpText() {
      return sprintf(
        s__('ApplicationSettings|Any user that visits %{host} can create an account.'),
        {
          host: this.host,
        },
      );
    },
    requireAdminApprovalHelpText() {
      return sprintf(
        s__(
          'ApplicationSettings|Any user that visits %{host} and creates an account must be explicitly approved by an administrator before they can sign in. Only effective if new user accounts are allowed.',
        ),
        {
          host: this.host,
        },
      );
    },
  },
  methods: {
    addBeforeSubmitHook(hook) {
      this.beforeSubmitHooks.push(hook);
    },
    handleFormSubmit() {
      const shouldPreventSubmit = this.beforeSubmitHooks.some((hook) => hook());
      if (shouldPreventSubmit) return;
      this.submitForm();
    },
    setFormValue({ name, value }) {
      this.form = {
        ...this.form,
        [name]: value,
      };
    },
    handleCheckUsersAutoApproval(value) {
      this.canUsersBeAccidentallyApproved = value;
    },
    async submitForm() {
      // the nextTick is to ensure the form is updated before we submit it
      await this.$nextTick();
      this.$refs.form.submit();
    },
    submitFormWithAutoApproval() {
      this.form.shouldProceedWithAutoApproval = true;
      this.submitForm();
    },
    submitFormWithoutAutoApproval() {
      this.form.shouldProceedWithAutoApproval = false;
      this.submitForm();
    },
  },
  i18n: {
    domainPlaceholder: s__('ApplicationSettings|domain.com'),
  },
};
</script>

<template>
  <form
    ref="form"
    accept-charset="UTF-8"
    data-testid="form"
    method="post"
    :action="settingsPath"
    enctype="multipart/form-data"
  >
    <input type="hidden" name="utf8" value="✓" />
    <input type="hidden" name="_method" value="patch" />
    <input type="hidden" name="authenticity_token" :value="$options.csrf.token" />

    <section class="gl-mb-8">
      <signup-checkbox
        v-model="form.signupEnabled"
        class="gl-mb-5"
        name="application_setting[signup_enabled]"
        :help-text="signupEnabledHelpText"
        :label="s__('ApplicationSettings|Allow new user accounts')"
        data-testid="signup-enabled-checkbox"
      />

      <signup-checkbox
        v-model="form.requireAdminApproval"
        class="gl-mb-5"
        name="application_setting[require_admin_approval_after_user_signup]"
        :help-text="requireAdminApprovalHelpText"
        :label="s__('ApplicationSettings|Require admin approval for new user accounts')"
        data-testid="require-admin-approval-checkbox"
      />

      <gl-form-group :label="s__('ApplicationSettings|Email confirmation settings')">
        <gl-form-radio-group
          v-model="form.emailConfirmationSetting"
          name="application_setting[email_confirmation_setting]"
        >
          <gl-form-radio value="off">
            {{ s__('ApplicationSettings|Off') }}
            <template #help>
              {{
                s__(
                  'ApplicationSettings|New users can create an account without confirming their email address.',
                )
              }}
            </template>
          </gl-form-radio>

          <gl-form-radio value="soft">
            {{ s__('ApplicationSettings|Soft') }}

            <template #help>
              {{
                s__(
                  'ApplicationSettings|Send a confirmation email when a user creates an account. New users can sign in immediately, but must confirm their email address within three days.',
                )
              }}
            </template>
          </gl-form-radio>

          <gl-form-radio value="hard">
            {{ s__('ApplicationSettings|Hard') }}
            <template #help>
              {{
                s__(
                  'ApplicationSettings|Send a confirmation email when a user creates an account. New users must confirm their email address before they can sign in.',
                )
              }}
            </template>
          </gl-form-radio>
        </gl-form-radio-group>
      </gl-form-group>

      <input
        type="hidden"
        name="application_setting[auto_approve_pending_users]"
        :value="form.shouldProceedWithAutoApproval"
      />

      <seat-control-section
        @check-users-auto-approval="handleCheckUsersAutoApproval"
        @submit="submitForm"
      />

      <gl-form-group
        :label="s__('ApplicationSettings|Minimum password length (number of characters)')"
        label-for="minimum_password_length"
      >
        <gl-form-input
          id="minimum_password_length"
          v-model="form.minimumPasswordLength"
          :min="form.minimumPasswordLengthMin"
          :max="form.minimumPasswordLengthMax"
          type="number"
          name="application_setting[minimum_password_length]"
        />

        <template #description>
          <gl-sprintf
            :message="
              s__('ApplicationSettings|See %{linkStart}password policy guidelines%{linkEnd}.')
            "
          >
            <template #link="{ content }">
              <gl-link :href="form.minimumPasswordLengthHelpLink" target="_blank">{{
                content
              }}</gl-link>
            </template>
          </gl-sprintf>
        </template>
      </gl-form-group>

      <password-complexity-checkbox-group
        v-if="glLicensedFeatures.passwordComplexity"
        @set-password-complexity="setFormValue"
      />
      <gl-form-group
        :description="
          s__(
            'ApplicationSettings|Only users with email addresses that match these domains can create accounts. Wildcards allowed. Enter multiple entries on separate lines. Example: domain.com, *.domain.com',
          )
        "
        :label="s__('ApplicationSettings|Domains allowed for new users')"
      >
        <textarea
          v-model="form.domainAllowlistRaw"
          :placeholder="$options.i18n.domainPlaceholder"
          rows="8"
          class="form-control gl-form-input"
          name="application_setting[domain_allowlist_raw]"
        ></textarea>
      </gl-form-group>

      <gl-form-group
        :label="s__('ApplicationSettings|Domain denylist')"
        label-for="domain_denylist_enabled"
      >
        <signup-checkbox
          id="domain_denylist_enabled"
          v-model="form.domainDenylistEnabled"
          name="application_setting[domain_denylist_enabled]"
          :label="s__('ApplicationSettings|Enable domain denylist for new users')"
        />
      </gl-form-group>

      <gl-form-radio-group v-model="form.denylistType" name="denylist_type" class="gl-mb-5">
        <gl-form-radio :value="$options.DENYLIST_TYPE_FILE">{{
          s__('ApplicationSettings|Upload denylist file')
        }}</gl-form-radio>
        <gl-form-radio :value="$options.DENYLIST_TYPE_RAW">{{
          s__('ApplicationSettings|Enter denylist manually')
        }}</gl-form-radio>
      </gl-form-radio-group>

      <gl-form-group
        v-if="form.denylistType === $options.DENYLIST_TYPE_FILE"
        :description="
          s__(
            'ApplicationSettings|Users with email addresses that match these domains cannot create accounts. Wildcards allowed. Use separate lines or commas for multiple entries.',
          )
        "
        :label="s__('ApplicationSettings|Denylist file')"
        label-for="domain-denylist-file-input"
        data-testid="domain-denylist-file-input-group"
      >
        <input
          id="domain-denylist-file-input"
          class="form-control gl-form-input"
          type="file"
          accept=".txt,.conf"
          name="application_setting[domain_denylist_file]"
        />
      </gl-form-group>

      <gl-form-group
        v-if="form.denylistType !== $options.DENYLIST_TYPE_FILE"
        :description="
          s__(
            'ApplicationSettings|Users with email addresses that match these domains cannot create accounts. Wildcards allowed. Enter multiple entries on separate lines. Example: domain.com, *.domain.com',
          )
        "
        :label="s__('ApplicationSettings|Domains denied to new users')"
        data-testid="domain-denylist-raw-input-group"
      >
        <textarea
          v-model="form.domainDenylistRaw"
          :placeholder="$options.i18n.domainPlaceholder"
          rows="8"
          class="form-control gl-form-input"
          name="application_setting[domain_denylist_raw]"
        ></textarea>
      </gl-form-group>

      <gl-form-group
        :label="s__('ApplicationSettings|Email restrictions')"
        label-for="email_restrictions_enabled"
      >
        <signup-checkbox
          id="email_restrictions_enabled"
          v-model="form.emailRestrictionsEnabled"
          name="application_setting[email_restrictions_enabled]"
          :label="s__('ApplicationSettings|Enable email restrictions for new users')"
        />
      </gl-form-group>

      <gl-form-group
        :label="s__('ApplicationSettings|Email restrictions for new users')"
        label-for="email_restrictions"
      >
        <textarea
          id="email_restrictions"
          v-model="form.emailRestrictions"
          rows="4"
          class="form-control gl-form-input"
          name="application_setting[email_restrictions]"
        ></textarea>

        <template #description>
          <gl-sprintf
            :message="
              s__(
                'ApplicationSettings|Restricts new user email addresses to those that match this regex. %{linkStart}What is the supported syntax?%{linkEnd}',
              )
            "
          >
            <template #link="{ content }">
              <gl-link :href="form.supportedSyntaxLinkUrl" target="_blank">{{ content }}</gl-link>
            </template>
          </gl-sprintf>
        </template>
      </gl-form-group>

      <gl-form-group
        :label="s__('ApplicationSettings|Text shown to new users')"
        label-for="after_sign_up_text"
        :description="s__('ApplicationSettings|Text shown to a new user. Markdown enabled.')"
      >
        <textarea
          id="after_sign_up_text"
          v-model="form.afterSignUpText"
          rows="4"
          class="form-control gl-form-input"
          name="application_setting[after_sign_up_text]"
        ></textarea>
      </gl-form-group>
    </section>

    <gl-button
      data-testid="save-changes-button"
      variant="confirm"
      @click.prevent="handleFormSubmit"
      >{{ s__('ApplicationSettings|Save changes') }}</gl-button
    >

    <before-submit-approve-users-modal
      :id="approveUsersModalId"
      @primary="submitFormWithAutoApproval"
      @secondary="submitFormWithoutAutoApproval"
    />
  </form>
</template>
