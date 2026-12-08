<script>
import { GlLink, GlIcon } from '@gitlab/ui';
// eslint-disable-next-line no-restricted-imports
import { mapGetters } from 'vuex';
import { __ } from '~/locale';

export default {
  name: 'GeoSiteCoreDetails',
  components: {
    GlLink,
    GlIcon,
  },
  props: {
    site: {
      type: Object,
      required: true,
    },
  },
  computed: {
    ...mapGetters(['siteHasVersionMismatch']),
    siteVersion() {
      if (!this.site.version || !this.site.revision) {
        return __('Unknown');
      }
      return `${this.site.version} (${this.site.revision})`;
    },
    hasMismatchVersion() {
      return this.siteHasVersionMismatch(this.site.id);
    },
  },
};
</script>

<template>
  <div class="geo-site-core-details-grid-columns gl-grid @lg/panel:!gl-block">
    <div class="gl-flex gl-flex-col @lg/panel:gl-mb-5">
      <span>{{ s__('Geo|External URL') }}</span>
      <gl-link
        class="gl-font-bold gl-text-default gl-underline"
        :href="site.url"
        target="_blank"
        rel="noopener noreferrer"
      >
        {{ site.url }}
        <gl-icon name="external-link" class="gl-ml-1" />
      </gl-link>
    </div>
    <div class="gl-flex gl-flex-col @lg/panel:gl-my-5">
      <span>{{ s__('Geo|Internal URL') }}</span>
      <span class="gl-font-bold" data-testid="site-internal-url">{{ site.internalUrl }}</span>
    </div>
    <div class="gl-flex gl-flex-col @lg/panel:gl-mt-5">
      <span>{{ __('GitLab version') }}</span>
      <span
        :class="{ 'gl-text-danger': hasMismatchVersion }"
        class="gl-font-bold"
        data-testid="site-version"
      >
        {{ siteVersion }}
      </span>
    </div>
  </div>
</template>
