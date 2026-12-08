<script>
import { GlBadge, GlTooltipDirective } from '@gitlab/ui';
import { __, s__, sprintf } from '~/locale';
import { convertEnvironmentScope } from '~/ci/common/private/ci_environments_dropdown';
import { localeDateFormat } from '~/lib/utils/datetime_utility';
import ClipboardButton from '~/vue_shared/components/clipboard_button.vue';
import {
  ALL_BRANCHES_OPTION,
  ALL_BRANCHES_TOGGLE_TEXT,
  SECRET_STATUS,
  SECRET_STATUS_ICONS_OPTICALLY_ALIGNED,
} from '../../constants';

export default {
  name: 'SecretDetails',
  components: {
    ClipboardButton,
    GlBadge,
  },
  directives: {
    GlTooltip: GlTooltipDirective,
  },
  props: {
    secret: {
      type: Object,
      required: true,
    },
  },
  computed: {
    // Project secrets name a branch; group secrets can only be limited to protected branches.
    branchesText() {
      if (this.secret.protected) {
        return s__('SecretsManager|Protected branches only');
      }

      return this.secret.branch && this.secret.branch !== ALL_BRANCHES_OPTION.value
        ? this.secret.branch
        : ALL_BRANCHES_TOGGLE_TEXT;
    },
    descriptionText() {
      return this.secret.description || __('None');
    },
    environmentText() {
      return convertEnvironmentScope(this.secret.environment);
    },
    rotationReminderText() {
      const nextReminderAt = this.secret.rotationInfo?.nextReminderAt;
      if (nextReminderAt) {
        const formattedDate = localeDateFormat.asDate.format(new Date(nextReminderAt));
        return sprintf(s__('SecretRotation|%{date} (Repeats every %{days} days)'), {
          date: formattedDate,
          days: this.secret.rotationInfo?.rotationIntervalDays,
        });
      }

      return __('None');
    },
  },
  SECRET_STATUS,
  SECRET_STATUS_ICONS_OPTICALLY_ALIGNED,
};
</script>
<template>
  <dl class="gl-mt-5 gl-flex gl-flex-col gl-gap-6">
    <div>
      <dt class="gl-mb-2">{{ __('Name') }}</dt>
      <dd class="gl-mb-0 gl-flex gl-flex-wrap gl-items-center gl-gap-3">
        <span data-testid="secret-details-name">{{ secret.name }}</span>
        <clipboard-button
          :text="secret.name"
          :title="s__('SecretsManager|Copy secret name')"
          size="small"
          category="tertiary"
          data-testid="secret-details-copy-name"
        />
        <gl-badge
          v-gl-tooltip.right
          :title="$options.SECRET_STATUS[secret.status].description"
          :icon="$options.SECRET_STATUS[secret.status].icon"
          :variant="$options.SECRET_STATUS[secret.status].variant"
          :icon-optically-aligned="
            $options.SECRET_STATUS_ICONS_OPTICALLY_ALIGNED.includes(secret.status)
          "
          data-testid="secret-details-health-status"
        >
          {{ $options.SECRET_STATUS[secret.status].text }}
        </gl-badge>
      </dd>
    </div>
    <div>
      <dt class="gl-mb-2">{{ __('Description') }}</dt>
      <dd
        class="gl-mb-0"
        :class="{ 'gl-text-subtle': !secret.description }"
        data-testid="secret-details-description"
      >
        {{ descriptionText }}
      </dd>
    </div>
    <div>
      <dt class="gl-mb-2">{{ __('Environments') }}</dt>
      <dd class="gl-mb-0 gl-flex gl-items-center gl-gap-3">
        <span v-if="secret.environment" data-testid="secret-details-environments">
          {{ environmentText }}
        </span>
        <clipboard-button
          v-if="secret.environment"
          :text="secret.environment"
          :title="__('Copy environment')"
          size="small"
          category="tertiary"
          data-testid="secret-details-copy-environment"
        />
        <span v-else class="gl-text-subtle" data-testid="secret-details-environments">
          {{ __('None') }}
        </span>
      </dd>
    </div>
    <div>
      <dt class="gl-mb-2">{{ __('Branches') }}</dt>
      <dd class="gl-mb-0" data-testid="secret-details-branches">{{ branchesText }}</dd>
    </div>
    <div>
      <dt class="gl-mb-2">{{ s__('SecretRotation|Rotation reminder') }}</dt>
      <dd
        class="gl-mb-0"
        :class="{ 'gl-text-subtle': !secret.rotationInfo }"
        data-testid="secret-details-rotation-reminder"
      >
        {{ rotationReminderText }}
      </dd>
    </div>
  </dl>
</template>
