<script>
import {
  GlButton,
  GlSprintf,
  GlLink,
  GlIcon,
  GlFormGroup,
  GlFormInput,
  GlFormCheckbox,
} from '@gitlab/ui';
import { mapActions, mapState, mapWritableState } from 'pinia';
import { helpPagePath } from '~/helpers/help_page_helper';
import SettingsBlock from '~/vue_shared/components/settings/settings_block.vue';
import { __, s__ } from '~/locale';
import { useStatusPageSettings } from '../store';

export default {
  name: 'SettingsForm',
  components: {
    GlButton,
    GlSprintf,
    GlLink,
    GlFormGroup,
    GlFormInput,
    GlIcon,
    GlFormCheckbox,
    SettingsBlock,
  },
  i18n: {
    url: {
      label: s__('StatusPage|Status page URL'),
      linkText: __('Configuration help'),
    },
    bucket: {
      label: s__('StatusPage|S3 Bucket name'),
      helpText: s__('StatusPage|Bucket %{docsLink}'),
      linkText: s__('StatusPage|configuration documentation'),
    },
    region: {
      label: s__('StatusPage|AWS region'),
      helpText: s__('StatusPage|AWS %{docsLink}'),
      linkText: s__('StatusPage|configuration documentation'),
    },
    accessKey: {
      label: s__('StatusPage|AWS access key ID'),
    },
    secretAccessKey: {
      label: s__('StatusPage|AWS Secret access key'),
    },
  },
  computed: {
    ...mapState(useStatusPageSettings, ['loading']),
    ...mapWritableState(useStatusPageSettings, [
      'enabled',
      'url',
      'bucketName',
      'region',
      'awsAccessKey',
      'awsSecretKey',
    ]),
    statusPageHelpUrl() {
      return helpPagePath('/operations/incident_management/status_page', {
        anchor: 'configure-gitlab-with-cloud-provider-information',
      });
    },
  },
  methods: {
    ...mapActions(useStatusPageSettings, ['updateStatusPageSettings']),
  },
};
</script>

<template>
  <settings-block
    id="status-page"
    :title="s__('StatusPage|Status page')"
    class="js-status-page-settings"
  >
    <template #description>
      <span ref="sectionSubHeader">{{
        s__(
          'StatusPage|Configure file storage settings to link issues in this project to an external status page.',
        )
      }}</span>
    </template>

    <template #default>
      <!-- eslint-disable @gitlab/vue-require-i18n-attribute-strings -->
      <p>
        <gl-sprintf
          :message="
            s__(
              'StatusPage|To publish incidents to an external status page, GitLab stores a JSON file in your Amazon S3 account at a location that your external status page service can access. Make sure to also set up %{docsLink}',
            )
          "
        >
          <template #docsLink>
            <gl-link target="_blank" :href="statusPageHelpUrl">
              <span>{{ s__('StatusPage|your status page frontend.') }}</span>
            </gl-link>
          </template>
        </gl-sprintf>
      </p>
      <form ref="settingsForm" @submit.prevent="updateStatusPageSettings">
        <gl-form-group class="!gl-mb-5 gl-pl-0">
          <gl-form-checkbox v-model="enabled">
            <span class="gl-font-bold">{{ s__('StatusPage|Active') }}</span></gl-form-checkbox
          >
        </gl-form-group>

        <gl-form-group
          :label="$options.i18n.url.label"
          label-size="sm"
          label-for="status-page-url"
          class="gl-col-8 gl-col-md-9 !gl-mb-5 gl-pl-0"
        >
          <gl-form-input id="status-page-url" v-model="url" />
          <p class="form-text gl-text-subtle">
            <gl-link target="_blank" :href="statusPageHelpUrl">
              {{ $options.i18n.url.linkText }}
            </gl-link>
          </p>
        </gl-form-group>

        <gl-form-group
          :label="$options.i18n.bucket.label"
          label-size="sm"
          label-for="status-page-s3-bucket-name"
          class="gl-col-8 gl-col-md-9 !gl-mb-5 gl-pl-0"
        >
          <gl-form-input id="status-page-s3-bucket-name" v-model="bucketName" />
          <p class="form-text gl-text-subtle">
            <gl-sprintf :message="$options.i18n.bucket.helpText">
              <template #docsLink>
                <gl-link
                  target="_blank"
                  href="https://docs.aws.amazon.com/AmazonS3/latest/dev/HostingWebsiteOnS3Setup.html"
                >
                  <span>{{ $options.i18n.bucket.linkText }}</span>
                  <gl-icon
                    name="external-link"
                    :aria-label="__('(external link)')"
                    class="vertical-align-middle"
                  />
                </gl-link>
              </template>
            </gl-sprintf>
          </p>
        </gl-form-group>

        <gl-form-group
          :label="$options.i18n.region.label"
          label-size="sm"
          label-for="status-page-aws-region"
          class="gl-col-8 gl-col-md-9 !gl-mb-5 gl-pl-0"
        >
          <gl-form-input
            id="status-page-aws-region"
            v-model="region"
            placeholder="example: us-west-2"
          />
          <p class="form-text gl-text-subtle">
            <gl-sprintf :message="$options.i18n.region.helpText">
              <template #docsLink>
                <gl-link href="https://github.com/aws/aws-sdk-ruby#configuration" target="_blank">
                  <span>{{ $options.i18n.region.linkText }}</span>
                  <gl-icon
                    name="external-link"
                    :aria-label="__('(external link)')"
                    class="vertical-align-middle"
                  />
                </gl-link>
              </template>
            </gl-sprintf>
          </p>
        </gl-form-group>

        <gl-form-group
          :label="$options.i18n.accessKey.label"
          label-size="sm"
          label-for="status-page-aws-access-key"
          class="gl-col-8 gl-col-md-9 !gl-mb-5 gl-pl-0"
        >
          <gl-form-input id="status-page-aws-access-key" v-model="awsAccessKey" />
        </gl-form-group>

        <gl-form-group
          :label="$options.i18n.secretAccessKey.label"
          label-size="sm"
          label-for="status-page-aws-secret-access-key"
          class="gl-col-8 gl-col-md-9 !gl-mb-5 gl-pl-0"
        >
          <gl-form-input id="status-page-aws-secret-access-key" v-model="awsSecretKey" />
        </gl-form-group>
        <gl-button
          ref="submitBtn"
          :disabled="loading"
          variant="confirm"
          category="primary"
          type="submit"
          class="js-no-auto-disable"
        >
          {{ __('Save changes') }}
        </gl-button>
      </form>
    </template>
  </settings-block>
</template>
