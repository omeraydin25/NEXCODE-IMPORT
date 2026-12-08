<script>
import {
  GlButton,
  GlDisclosureDropdownItem,
  GlTooltipDirective,
  GlAnimatedNotificationIcon,
  GlModalDirective,
  GlToastMixin,
} from '@gitlab/ui';
import { __, s__ } from '~/locale';
import { isLoggedIn } from '~/lib/utils/common_utils';
import PanelActionsPortal from '~/vue_shared/components/panel_actions_portal.vue';
import wikiPageQuery from '~/wikis/graphql/wiki_page.query.graphql';
import wikiPageSubscribeMutation from '~/wikis/graphql/wiki_page_subscribe.mutation.graphql';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import { withBackUrl } from '../utils';
import WikiMoreDropdown from './wiki_more_dropdown.vue';
import RestoreVersionModal from './restore_version_modal.vue';

export default {
  name: 'WikiHeader',
  components: {
    GlButton,
    GlDisclosureDropdownItem,
    GlAnimatedNotificationIcon,
    WikiMoreDropdown,
    PanelActionsPortal,
    RestoreVersionModal,
  },
  directives: {
    GlTooltip: GlTooltipDirective,
    GlModal: GlModalDirective,
  },
  mixins: [GlToastMixin],
  inject: {
    showEditButton: { default: null },
    showRestoreVersionButton: { default: null },
    isPageTemplate: { default: null },
    createFromTemplateUrl: { default: null },
    queryVariables: { default: null },
  },
  emits: ['is-editing'],
  apollo: {
    wikiPage: {
      query: wikiPageQuery,
      variables() {
        return { ...this.queryVariables, skipDiscussions: true };
      },
    },
  },
  data() {
    return {
      changingSubState: false,
      wikiPage: {},
    };
  },
  computed: {
    createFromTemplateUrlWithBackUrl() {
      return withBackUrl(this.createFromTemplateUrl);
    },
    isLoggedIn() {
      return isLoggedIn();
    },
    showCreateFromTemplateButton() {
      return this.showEditButton && this.isPageTemplate && this.createFromTemplateUrl;
    },
    editTooltipText() {
      return this.isPageTemplate ? s__('Wiki|Edit template') : s__('Wiki|Edit page');
    },
    editTooltip() {
      return `${this.editTooltipText} <kbd class='flat gl-ml-2' aria-hidden=true>e</kbd>`;
    },
    isSubscribed() {
      return Boolean(this.wikiPage?.subscribed);
    },
    createFromTemplateItem() {
      return {
        text: this.$options.i18n.createFromTemplate,
        href: this.createFromTemplateUrlWithBackUrl,
        extraAttrs: { 'data-testid': 'wiki-create-from-template-item' },
      };
    },
    restoreVersionItem() {
      return {
        text: this.$options.i18n.restoreText,
        extraAttrs: { 'data-testid': 'wiki-restore-version-item' },
      };
    },
    subscribeTooltip() {
      return this.isSubscribed ? __('Notifications are on') : __('Notifications are off');
    },
  },
  mounted() {
    if (this.showEditButton) {
      document.addEventListener('keyup', this.onKeyUp);
    }
  },
  unmounted() {
    if (this.showEditButton) {
      document.removeEventListener('keyup', this.onKeyUp);
    }
  },
  methods: {
    onKeyUp(event) {
      const { tagName, isContentEditable } = event.currentTarget.activeElement;

      if (/input|textarea/i.test(tagName) || isContentEditable) return false;

      if (event.key === 'e') {
        this.setEditingMode();
      }

      return false;
    },
    setEditingMode() {
      this.$emit('is-editing', true);
    },
    async toggleSubscribe() {
      if (this.changingSubState) return;

      this.changingSubState = true;
      const newSubState = !this.wikiPage.subscribed;

      try {
        await this.$apollo.mutate({
          mutation: wikiPageSubscribeMutation,
          variables: {
            id: this.wikiPage.id,
            subscribed: newSubState,
          },
          optimisticResponse: {
            wikiPageSubscribe: {
              errors: [],
              wikiPage: {
                id: this.wikiPage.id,
                subscribed: newSubState,
              },
            },
          },
        });

        const message = newSubState
          ? __('Notifications turned on')
          : __('Notifications turned off');
        this.$toast.show(message);
      } catch (error) {
        this.handleSubscribeError(error, newSubState);
      }

      this.changingSubState = false;
    },
    handleSubscribeError(error, newSubState) {
      const message = newSubState
        ? __('An error occurred while subscribing to this page. Please try again later.')
        : __('An error occurred while unsubscribing from this page. Please try again later.');

      this.$toast.show(message);
      Sentry.captureException(error);
    },
  },
  i18n: {
    restoreText: __('Restore this version'),
    createFromTemplate: s__('Wiki|Create from template'),
  },
  modal: {
    restoreVersionModalId: 'wiki-restore-version-modal',
  },
};
</script>

<template>
  <div>
    <panel-actions-portal>
      <gl-button
        v-if="showCreateFromTemplateButton"
        v-gl-tooltip.bottom.html
        :title="s__('Wiki|Create a new wiki page using this template')"
        category="tertiary"
        size="small"
        class="gl-hidden @md/panel:gl-inline-flex"
        data-testid="wiki-create-from-template-button"
        :href="createFromTemplateUrlWithBackUrl"
      >
        {{ $options.i18n.createFromTemplate }}
      </gl-button>

      <gl-button
        v-if="showRestoreVersionButton"
        v-gl-modal="$options.modal.restoreVersionModalId"
        category="tertiary"
        size="small"
        class="gl-hidden @md/panel:gl-inline-flex"
        data-testid="wiki-restore-version-button"
      >
        {{ $options.i18n.restoreText }}
      </gl-button>

      <gl-button
        v-if="showEditButton"
        v-gl-tooltip.bottom.html
        :title="editTooltip"
        category="tertiary"
        size="small"
        data-testid="wiki-edit-button"
        @click="setEditingMode"
      >
        {{ __('Edit') }}
      </gl-button>

      <gl-button
        v-if="isLoggedIn"
        v-gl-tooltip.bottom="subscribeTooltip"
        :disabled="!wikiPage?.id"
        :selected="isSubscribed"
        :aria-label="__('Notifications')"
        :aria-pressed="String(isSubscribed)"
        category="tertiary"
        size="small"
        class="btn-icon"
        data-testid="wiki-subscribe-button"
        @click="toggleSubscribe"
      >
        <gl-animated-notification-icon :is-on="!isSubscribed" class="gl-button-icon" />
      </gl-button>

      <wiki-more-dropdown>
        <template v-if="showCreateFromTemplateButton || showRestoreVersionButton" #default>
          <gl-disclosure-dropdown-item
            v-if="showCreateFromTemplateButton"
            :item="createFromTemplateItem"
            icon="doc-new"
          />
          <gl-disclosure-dropdown-item
            v-if="showRestoreVersionButton"
            v-gl-modal="$options.modal.restoreVersionModalId"
            :item="restoreVersionItem"
            icon="retry"
          />
        </template>
      </wiki-more-dropdown>
    </panel-actions-portal>

    <restore-version-modal :modal-id="$options.modal.restoreVersionModalId" />
  </div>
</template>
