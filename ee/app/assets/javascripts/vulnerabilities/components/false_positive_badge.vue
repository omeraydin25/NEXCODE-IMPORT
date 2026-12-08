<script>
import { GlPopover, GlBadge, GlSprintf, GlLink } from '@gitlab/ui';
import { DOC_PATH_VULNERABILITY_DETAILS } from 'ee/security_dashboard/constants';

export default {
  name: 'FalsePositiveBadge',
  components: {
    GlPopover,
    GlBadge,
    GlSprintf,
    GlLink,
  },
  inject: {
    canViewFalsePositive: {
      default: false,
    },
  },
  methods: {
    /**
     * BVPopover retrieves the target during the `beforeDestroy` hook to deregister attached
     * events. Since during `beforeDestroy` refs are `undefined`, it throws a warning in the
     * console because we're trying to access the `$el` property of `undefined`. Optional
     * chaining is not working in templates, which is why the method is used.
     *
     * See more on https://gitlab.com/gitlab-org/gitlab/-/merge_requests/49628#note_464803276
     */
    target() {
      return this.$refs.badge?.$el;
    },
  },
  DOC_PATH_VULNERABILITY_DETAILS,
};
</script>

<template>
  <div v-if="canViewFalsePositive" class="gl-inline-block">
    <gl-badge ref="badge" icon="false-positive" variant="warning" />
    <gl-popover
      ref="popover"
      :target="target"
      :title="s__('Vulnerability|False positive detected')"
      placement="top"
    >
      <gl-sprintf
        :message="
          s__(
            'Vulnerability|The scanner determined this vulnerability to be a false positive. Verify the evaluation before changing its status. %{linkStart}Learn more about false positive detection.%{linkEnd}',
          )
        "
      >
        <template #link="{ content }">
          <gl-link
            class="gl-text-sm"
            :href="$options.DOC_PATH_VULNERABILITY_DETAILS"
            target="_blank"
          >
            {{ content }}
          </gl-link>
        </template>
      </gl-sprintf>
    </gl-popover>
  </div>
</template>
