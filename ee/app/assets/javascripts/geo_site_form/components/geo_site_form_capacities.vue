<script>
import { GlFormGroup, GlFormInput, GlLink } from '@gitlab/ui';
// eslint-disable-next-line no-restricted-imports
import { mapActions, mapState } from 'vuex';
import { n__, s__, sprintf } from '~/locale';
import {
  BLOB_DOWNLOAD_TIMEOUT,
  VALIDATION_FIELD_KEYS,
  REVERIFICATION_MORE_INFO,
  BACKFILL_MORE_INFO,
} from '../constants';
import { validateCapacity, validateBlobDownloadTimeout } from '../validations';

const formatHours = (seconds) => n__('%d hour', '%d hours', seconds / 3600);

export default {
  name: 'GeoSiteFormCapacities',
  components: {
    GlFormGroup,
    GlFormInput,
    GlLink,
  },
  props: {
    siteData: {
      type: Object,
      required: true,
    },
  },
  data() {
    return {
      formGroups: [
        {
          id: 'site-repository-capacity-field',
          label: s__('Geo|Repository synchronization concurrency limit'),
          key: VALIDATION_FIELD_KEYS.REPOS_MAX_CAPACITY,
          conditional: 'secondary',
        },
        {
          id: 'site-file-capacity-field',
          label: s__('Geo|File synchronization concurrency limit'),
          key: VALIDATION_FIELD_KEYS.FILES_MAX_CAPACITY,
          conditional: 'secondary',
        },
        {
          id: 'site-blob-download-timeout-field',
          label: s__('Geo|Blob download timeout'),
          description: sprintf(
            s__(
              'Geo|Maximum time in seconds for blob downloads. Default: %{defaultSeconds} (%{defaultHours}). Maximum: %{maxSeconds} (%{maxHours}).',
            ),
            {
              defaultSeconds: BLOB_DOWNLOAD_TIMEOUT.default,
              defaultHours: formatHours(BLOB_DOWNLOAD_TIMEOUT.default),
              maxSeconds: BLOB_DOWNLOAD_TIMEOUT.max,
              maxHours: formatHours(BLOB_DOWNLOAD_TIMEOUT.max),
            },
          ),
          key: VALIDATION_FIELD_KEYS.BLOB_DOWNLOAD_TIMEOUT,
          validate: validateBlobDownloadTimeout,
          conditional: 'secondary',
        },
        {
          id: 'site-container-repository-capacity-field',
          label: s__('Geo|Container repositories synchronization concurrency limit'),
          key: VALIDATION_FIELD_KEYS.CONTAINER_REPOSITORIES_MAX_CAPACITY,
          conditional: 'secondary',
        },
        {
          id: 'site-verification-capacity-field',
          label: s__('Geo|Verification concurrency limit'),
          key: VALIDATION_FIELD_KEYS.VERIFICATION_MAX_CAPACITY,
        },
        {
          id: 'site-reverification-interval-field',
          label: s__('Geo|Re-verification interval'),
          description: s__('Geo|Minimum interval in days'),
          key: VALIDATION_FIELD_KEYS.MINIMUM_REVERIFICATION_INTERVAL,
          conditional: 'primary',
        },
      ],
    };
  },
  computed: {
    ...mapState(['formErrors']),
    visibleFormGroups() {
      return this.formGroups.filter((group) => {
        if (group.conditional) {
          return this.siteData.primary
            ? group.conditional === 'primary'
            : group.conditional === 'secondary';
        }
        return true;
      });
    },
    sectionDescription() {
      return this.siteData.primary
        ? s__('Geo|Set verification limit and frequency.')
        : s__(
            'Geo|Limit the number of concurrent operations this secondary site can run in the background.',
          );
    },
    sectionLink() {
      return this.siteData.primary ? REVERIFICATION_MORE_INFO : BACKFILL_MORE_INFO;
    },
  },
  methods: {
    ...mapActions(['setError']),
    checkCapacity({ key, label, validate = validateCapacity }) {
      this.setError({ key, error: validate({ data: this.siteData[key], label }) });
    },
  },
};
</script>

<template>
  <div>
    <h2 class="gl-my-5 gl-text-size-h2">{{ s__('Geo|Tuning settings') }}</h2>
    <p class="gl-mb-5">
      {{ sectionDescription }}
      <gl-link :href="sectionLink" target="_blank">{{ __('Learn more') }}</gl-link>
    </p>
    <gl-form-group
      v-for="formGroup in visibleFormGroups"
      :key="formGroup.id"
      :label="formGroup.label"
      :label-for="formGroup.id"
      :description="formGroup.description"
      :state="Boolean(formErrors[formGroup.key])"
      :invalid-feedback="formErrors[formGroup.key]"
    >
      <!-- eslint-disable vue/no-mutating-props -->
      <gl-form-input
        :id="formGroup.id"
        v-model="siteData[formGroup.key]"
        :class="{ 'is-invalid': Boolean(formErrors[formGroup.key]) }"
        class="sm:gl-max-w-xs"
        type="number"
        @update="checkCapacity(formGroup)"
      />
      <!-- eslint-enable vue/no-mutating-props -->
    </gl-form-group>
  </div>
</template>
