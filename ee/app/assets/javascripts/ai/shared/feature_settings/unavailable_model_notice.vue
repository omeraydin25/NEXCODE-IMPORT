<script>
import { GlIcon, GlPopover, GlSprintf } from '@gitlab/ui';
import { uniqueId } from 'lodash-es';
import { s__ } from '~/locale';

export default {
  name: 'UnavailableModelNotice',
  components: {
    GlIcon,
    GlPopover,
    GlSprintf,
  },
  props: {
    modelName: {
      type: String,
      required: true,
    },
  },
  data() {
    return {
      iconId: uniqueId('unavailable-model-notice-'),
    };
  },
  i18n: {
    title: s__('AdminAIPoweredFeatures|Selected model no longer available'),
  },
};
</script>
<template>
  <span class="gl-inline-flex gl-shrink-0">
    <gl-icon
      :id="iconId"
      name="warning"
      variant="warning"
      tabindex="0"
      :aria-label="$options.i18n.title"
      data-testid="unavailable-model-notice-icon"
    />
    <gl-popover :target="iconId" :title="$options.i18n.title" placement="top" boundary="viewport">
      <span data-testid="unavailable-model-notice">
        <gl-sprintf
          :message="
            s__(
              'AdminAIPoweredFeatures|The model that you had selected for this feature, %{modelName}, is no longer available for this feature. The feature uses the GitLab default model until you select another model.',
            )
          "
        >
          <template #modelName>
            <strong>{{ modelName }}</strong>
          </template>
        </gl-sprintf>
      </span>
    </gl-popover>
  </span>
</template>
