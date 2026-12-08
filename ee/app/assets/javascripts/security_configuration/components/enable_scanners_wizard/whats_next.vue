<script>
import { GlCard, GlLink } from '@gitlab/ui';
import secureIllustrationUrl from '@gitlab/svgs/dist/illustrations/secure-sm.svg?url';
import scanAlertIllustrationUrl from '@gitlab/svgs/dist/illustrations/scan-alert-sm.svg?url';
import secretsIllustrationUrl from '@gitlab/svgs/dist/illustrations/empty-state/empty-secrets-md.svg?url';
import {
  groupSecretsPath,
  groupSecurityConfigurationPath,
  groupSecurityVulnerabilitiesPath,
} from 'ee/lib/utils/path_helpers/group';

export default {
  name: 'EnableScannersWhatsNext',
  components: {
    GlCard,
    GlLink,
  },
  inject: ['groupFullPath', 'canReadSecrets'],
  computed: {
    scannerCoveragePath() {
      return groupSecurityConfigurationPath(this.groupFullPath, { tab: 'scanners' });
    },
    vulnerabilityReportPath() {
      return groupSecurityVulnerabilitiesPath(this.groupFullPath);
    },
    secretsManagerPath() {
      return groupSecretsPath(this.groupFullPath);
    },
  },
  secureIllustrationUrl,
  scanAlertIllustrationUrl,
  secretsIllustrationUrl,
};
</script>
<template>
  <section class="gl-mt-6" :class="{ '@md/panel:gl-mx-auto @md/panel:gl-w-2/3': !canReadSecrets }">
    <h2 class="gl-heading-3 gl-mb-2">{{ s__("SecurityConfiguration|What's next?") }}</h2>
    <p class="gl-text-subtle">
      {{ s__('SecurityConfiguration|A few things worth doing while the rollout finishes.') }}
    </p>
    <div
      class="gl-grid gl-gap-5"
      :class="canReadSecrets ? '@md/panel:gl-grid-cols-3' : '@md/panel:gl-grid-cols-2'"
    >
      <gl-card
        body-class="gl-flex gl-flex-col gl-items-start gl-gap-3"
        data-testid="scanner-coverage-card"
      >
        <template #header>
          <h3 class="gl-m-0 gl-text-base">
            {{ s__('SecurityConfiguration|Check scanner coverage') }}
          </h3>
        </template>
        <img :src="$options.secureIllustrationUrl" :alt="''" width="72" height="72" />
        <p class="gl-m-0">
          {{
            s__(
              "SecurityConfiguration|Each capability acts on its scanner's findings, so it has nothing to work on where that scanner isn't running.",
            )
          }}
        </p>
        <template #footer>
          <gl-link :href="scannerCoveragePath">
            {{ s__('SecurityConfiguration|Review scanner coverage') }}
          </gl-link>
        </template>
      </gl-card>

      <gl-card
        body-class="gl-flex gl-flex-col gl-items-start gl-gap-3"
        data-testid="vulnerability-report-card"
      >
        <template #header>
          <h3 class="gl-m-0 gl-text-base">
            {{ s__("SecurityConfiguration|Check what's left by hand") }}
          </h3>
        </template>
        <img :src="$options.scanAlertIllustrationUrl" :alt="''" width="72" height="72" />
        <p class="gl-m-0">
          {{
            s__(
              'SecurityConfiguration|Anything below a severity floor, or waiting on an on-demand capability, can be run from the vulnerability report.',
            )
          }}
        </p>
        <template #footer>
          <gl-link :href="vulnerabilityReportPath">
            {{ s__('SecurityConfiguration|Open vulnerability report') }}
          </gl-link>
        </template>
      </gl-card>

      <gl-card
        v-if="canReadSecrets"
        body-class="gl-flex gl-flex-col gl-items-start gl-gap-3"
        data-testid="secrets-manager-card"
      >
        <template #header>
          <h3 class="gl-m-0 gl-text-base">
            {{ s__('SecurityConfiguration|Secure your sensitive information') }}
          </h3>
        </template>
        <img :src="$options.secretsIllustrationUrl" :alt="''" width="72" height="72" />
        <p class="gl-m-0">
          {{
            s__(
              'SecurityConfiguration|Use Secrets Manager to store your sensitive credentials, and then safely use them in your processes.',
            )
          }}
        </p>
        <template #footer>
          <gl-link :href="secretsManagerPath">
            {{ s__('SecurityConfiguration|Go to Secrets Manager') }}
          </gl-link>
        </template>
      </gl-card>
    </div>
  </section>
</template>
