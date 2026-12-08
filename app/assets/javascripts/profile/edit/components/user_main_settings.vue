<script>
import { GlFormGroup, GlFormInput, GlFormTextarea, GlFormCheckbox, GlLink } from '@gitlab/ui';
import { helpPagePath } from '~/helpers/help_page_helper';
import { s__ } from '~/locale';
import { sanitize } from '~/lib/dompurify';
import UserEmailSetting from './user_email_setting.vue';

export default {
  name: 'UserMainSettings',
  components: {
    GlLink,
    GlFormGroup,
    GlFormInput,
    GlFormTextarea,
    GlFormCheckbox,
    UserEmailSetting,
  },
  i18n: {
    fullNameSafeDescription: sanitize(s__('Profiles|No "&lt;" or "&gt;" characters, please.'), {
      ALLOWED_TAGS: [],
    }),
  },
  props: {
    userSettings: {
      type: Object,
      required: true,
    },
    emailHelpText: {
      type: String,
      required: false,
      default: '',
    },
  },
  emits: ['change'],
  computed: {
    form: {
      get() {
        return this.userSettings;
      },
      set(value) {
        this.$emit('change', value);
      },
    },
    nameState() {
      return this.form.name.trim().length > 0;
    },
    fullNameDescription() {
      return this.nameState
        ? `${s__('Profiles|Enter your name, so people you know can recognize you.')} ${this.$options.i18n.fullNameSafeDescription}`
        : '';
    },
  },
  methods: {
    handleEmailSettingsChange(emailSettings) {
      this.$emit('change', {
        ...this.userSettings,
        ...emailSettings,
      });
    },
  },
  privatePageLink: helpPagePath('/user/profile/_index.md', {
    anchor: 'make-your-user-profile-page-private',
  }),
};
</script>

<template>
  <div>
    <gl-form-group
      :label="s__('Profiles|Full name')"
      :description="fullNameDescription"
      :state="nameState"
      :invalid-feedback="
        s__(
          'Profiles|Using emoji in names seems fun, but please try to set a status message instead',
        )
      "
      data-testid="full-name-group"
    >
      <gl-form-input v-model="form.name" width="lg" required :state="nameState" />
    </gl-form-group>
    <gl-form-group :label="s__('Profiles|User ID')" data-testid="user-id-group">
      <gl-form-input v-model="form.id" width="lg" readonly />
    </gl-form-group>
    <gl-form-group
      :label="s__('Profiles|Pronouns')"
      :description="s__('Profiles|Enter your pronouns to let people know how to refer to you.')"
      data-testid="pronouns-group"
    >
      <gl-form-input v-model="form.pronouns" width="lg" />
    </gl-form-group>
    <gl-form-group
      :label="s__('Profiles|Pronunciation')"
      :description="
        s__('Profiles|Enter how your name is pronounced to help people address you correctly.')
      "
      data-testid="pronunciation-group"
    >
      <gl-form-input v-model="form.pronunciation" width="lg" />
    </gl-form-group>
    <user-email-setting
      :user-email-settings="form"
      :email-help-text="emailHelpText"
      @change="handleEmailSettingsChange"
    />
    <gl-form-group :label="s__('Profiles|Website URL')" data-testid="website-url-group">
      <gl-form-input
        v-model="form.websiteUrl"
        width="lg"
        :placeholder="s__('Profiles|https://website.com')"
      />
    </gl-form-group>
    <gl-form-group :label="s__('Profiles|Location')" data-testid="location-group">
      <gl-form-input
        v-model="form.location"
        width="lg"
        :placeholder="s__('Profiles|City, country')"
      />
    </gl-form-group>
    <gl-form-group :label="s__('Profiles|Job title')" data-testid="job-title-group">
      <gl-form-input v-model="form.jobTitle" width="lg" />
    </gl-form-group>
    <gl-form-group :label="s__('Profiles|Organization')" data-testid="organization-group">
      <gl-form-input v-model="form.organization" width="lg" />
      <template #description>{{ s__('Profiles|Who you represent or work for.') }}</template>
    </gl-form-group>
    <gl-form-group
      :label="s__('Profiles|Bio')"
      :description="s__('Profiles|Tell us about yourself in fewer than 250 characters.')"
      data-testid="bio-group"
      class="gl-mb-6 gl-max-w-80"
    >
      <gl-form-textarea v-model="form.bio" rows="4" maxlength="250" />
    </gl-form-group>
    <div class="gl-border-t gl-pt-6">
      <gl-form-group :label="s__('Profiles|Private profile')" data-testid="private-profile-group">
        <gl-form-checkbox v-model="form.privateProfile" data-testid="private-profile-checkbox">
          {{ s__("Profiles|Don't display activity-related personal information on your profile.") }}
          <gl-link :href="$options.privatePageLink" data-testid="private-profile-link">{{
            s__('Profiles|what information is hidden?')
          }}</gl-link>
        </gl-form-checkbox>
      </gl-form-group>
      <gl-form-group
        :label="s__('Profiles|Private contributions')"
        data-testid="private-contributions-group"
      >
        <gl-form-checkbox v-model="form.includePrivateContributions">
          {{ s__('Profiles|Include private contributions on your profile') }}
          <template #help>
            {{
              s__(
                'Profiles|Choose to show contributions of private projects on your public profile without any project, repository or organization information.',
              )
            }}
          </template>
        </gl-form-checkbox>
      </gl-form-group>
      <gl-form-group
        :label="s__('Profiles|Achievements')"
        class="gl-mb-0"
        data-testid="achievements-group"
      >
        <gl-form-checkbox v-model="form.achievementsEnabled">
          {{ s__('Profiles|Notify me when I am awarded an achievement') }}
          <template #help>{{
            s__(
              'Profiles|Achievements you are awarded stay hidden until you accept them. Uncheck to stop receiving award notification emails.',
            )
          }}</template>
        </gl-form-checkbox>
      </gl-form-group>
    </div>
  </div>
</template>
