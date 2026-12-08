<script>
import { GlButton } from '@gitlab/ui';
import tanukiAiSvgUrl from '@gitlab/svgs/dist/illustrations/tanuki-ai-sm.svg?url';
import { helpPagePath } from '~/helpers/help_page_helper';
import {
  DUO_PANEL_EVENT_CLICK_SUBSCRIPTION_EXPIRED_LEARN_MORE,
  DUO_PANEL_EVENT_CLICK_SUBSCRIPTION_EXPIRED_UPGRADE,
  DUO_PANEL_EVENT_VIEW_SUBSCRIPTION_EXPIRED,
} from '../../constants';

export default {
  name: 'SubscriptionExpiredEmptyState',
  components: { GlButton },
  props: {
    buyAddonPath: { type: String, required: false, default: '' },
    canBuyAddon: { type: Boolean, required: true },
  },
  computed: {
    showUpgradeCta() {
      return this.canBuyAddon && Boolean(this.buyAddonPath);
    },
  },
  tanukiAiSvgUrl,
  dapDocs: helpPagePath('/user/duo_agent_platform/_index.md'),
  events: {
    view: DUO_PANEL_EVENT_VIEW_SUBSCRIPTION_EXPIRED,
    clickUpgrade: DUO_PANEL_EVENT_CLICK_SUBSCRIPTION_EXPIRED_UPGRADE,
    clickLearnMore: DUO_PANEL_EVENT_CLICK_SUBSCRIPTION_EXPIRED_LEARN_MORE,
  },
};
</script>

<template>
  <div
    class="gl-flex gl-w-full gl-flex-col gl-items-start gl-gap-4"
    data-testid="subscription-expired-empty-state"
    :data-event-tracking="$options.events.view"
    data-event-tracking-load="true"
  >
    <img
      :src="$options.tanukiAiSvgUrl"
      class="gl-h-10 gl-w-10"
      :alt="s__('DuoAgenticChat|GitLab Duo AI assistant')"
    />

    <h2 class="gl-my-0 gl-text-size-h2">
      {{ s__('DuoAgenticChat|Your GitLab Duo Agent Platform subscription has been cancelled') }}
    </h2>

    <p class="gl-m-0 gl-text-subtle" data-testid="subscription-expired-description">
      {{
        s__(
          'DuoAgenticChat|Your subscription has been cancelled. Repurchase to resume using GitLab Duo Agent Platform.',
        )
      }}
    </p>

    <div class="gl-flex gl-gap-4">
      <gl-button
        v-if="showUpgradeCta"
        :href="buyAddonPath"
        variant="confirm"
        category="primary"
        data-testid="subscription-expired-upgrade-button"
        :data-event-tracking="$options.events.clickUpgrade"
      >
        {{ s__('DuoAgenticChat|Repurchase Agent Platform') }}
      </gl-button>
      <gl-button
        :href="$options.dapDocs"
        target="_blank"
        data-testid="subscription-expired-learn-more-button"
        :data-event-tracking="$options.events.clickLearnMore"
      >
        {{ s__('DuoAgenticChat|Learn more') }}
      </gl-button>
    </div>
  </div>
</template>
