<script>
import { GlTabs, GlTab } from '@gitlab/ui';
import { settingsTabTitle } from '~/integrations/constants';
import { visitUrl } from '~/lib/utils/url_utility';

export default {
  name: 'ExclusionsTabs',
  components: {
    GlTabs,
    GlTab,
  },
  inject: {
    editPath: {
      default: '',
    },
  },
  i18n: {
    settingsTabTitle,
  },
  methods: {
    goToSettings() {
      visitUrl(this.editPath);
    },
  },
};
</script>

<template>
  <gl-tabs content-class="gl-p-0">
    <gl-tab :title="$options.i18n.settingsTabTitle" @click="goToSettings" />
    <gl-tab :title="s__('Integrations|Exclusions')" active />
  </gl-tabs>
</template>
