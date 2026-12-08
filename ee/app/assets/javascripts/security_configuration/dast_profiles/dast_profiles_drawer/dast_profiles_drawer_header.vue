<script>
import { isEmpty } from 'lodash-es';
import { GlButton } from '@gitlab/ui';
import { s__, sprintf } from '~/locale';
import { capitalizeFirstCharacter } from '~/lib/utils/text_utility';
import dastProfilesDrawerMixin from './dast_profiles_drawer_mixin';

export default {
  name: 'DastProfilesDrawerHeader',
  components: {
    GlButton,
  },
  mixins: [dastProfilesDrawerMixin()],
  props: {
    isEditingMode: {
      type: Boolean,
      required: false,
      default: true,
    },
    showNewProfileButton: {
      type: Boolean,
      required: false,
      default: true,
    },
  },
  emits: ['click'],
  computed: {
    drawerHeader() {
      return sprintf(s__('OnDemandScans|%{profileType} profile library'), {
        profileType: capitalizeFirstCharacter(this.profileType),
      });
    },
    editingModeHeader() {
      const header = !isEmpty(this.profile)
        ? s__('OnDemandScans|Edit %{profileType} profile')
        : s__('OnDemandScans|New %{profileType} profile');

      return sprintf(header, { profileType: this.profileType });
    },
  },
};
</script>

<template>
  <div class="gl-flex gl-w-full gl-items-center gl-justify-between">
    <h4 data-testid="drawer-header" class="gl-my-0 gl-mr-3 gl-text-size-h2">
      <template v-if="!isEditingMode">
        {{ drawerHeader }}
      </template>
      <template v-else>
        {{ editingModeHeader }}
      </template>
    </h4>
    <gl-button
      v-if="showNewProfileButton"
      class="gl-mr-4"
      variant="confirm"
      category="primary"
      size="small"
      data-testid="new-profile-button"
      @click="$emit('click')"
    >
      {{ s__('OnDemandScans|New profile') }}
    </gl-button>
  </div>
</template>
