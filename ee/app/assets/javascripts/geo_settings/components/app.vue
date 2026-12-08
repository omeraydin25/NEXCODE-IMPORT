<script>
import { GlLoadingIcon } from '@gitlab/ui';
import { mapActions, mapState } from 'pinia';
import PageHeading from '~/vue_shared/components/page_heading.vue';
import { VIEW_ADMIN_GEO_SETTINGS_PAGELOAD } from 'ee/geo_settings/constants';
import { InternalEvents } from '~/tracking';
import { useGeoSettings } from '../store';
import GeoSettingsForm from './geo_settings_form.vue';

export default {
  name: 'GeoSettingsApp',
  components: {
    GlLoadingIcon,
    GeoSettingsForm,
    PageHeading,
  },
  mixins: [InternalEvents.mixin()],
  computed: {
    ...mapState(useGeoSettings, ['isLoading']),
  },
  created() {
    this.fetchGeoSettings();
  },
  mounted() {
    this.trackEvent(VIEW_ADMIN_GEO_SETTINGS_PAGELOAD);
  },
  methods: {
    ...mapActions(useGeoSettings, ['fetchGeoSettings']),
  },
};
</script>

<template>
  <article data-testid="geoSettingsContainer">
    <page-heading :heading="s__('Geo|Geo Settings')">
      <template #description>
        {{
          s__(
            'Geo|Set the timeout in seconds to send a secondary site status to the primary and IPs allowed for the secondary sites.',
          )
        }}
      </template>
    </page-heading>
    <gl-loading-icon v-if="isLoading" size="xl" />
    <geo-settings-form v-else />
  </article>
</template>
