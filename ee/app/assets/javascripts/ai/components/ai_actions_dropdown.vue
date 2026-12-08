<script>
import {
  GlButton,
  GlDisclosureDropdown,
  GlIcon,
  GlLoadingIcon,
  GlTooltipDirective,
} from '@gitlab/ui';
import { fetchPolicies } from '~/lib/graphql';
import { __ } from '~/locale';
import { createAlert } from '~/alert';
import aiResponseSubscription from 'ee/graphql_shared/subscriptions/ai_completion_response.subscription.graphql';

const EVENTS = {
  replace: 'replace',
};

export default {
  name: 'AiActionsDropdown',
  components: {
    GlDisclosureDropdown,
    GlButton,
    GlLoadingIcon,
    GlIcon,
  },
  directives: {
    GlTooltip: GlTooltipDirective,
  },
  props: {
    actions: {
      type: Array,
      required: true,
    },
  },
  emits: ['replace', 'input'],
  data() {
    return {
      loading: false,
      errorAlert: null,
      method: undefined,
    };
  },
  computed: {
    subscriptionVariables() {
      return this.actions.reduce(
        (acc, action) => {
          if (action.subscriptionVariables) {
            Object.assign(acc, action.subscriptionVariables());
          }
          return acc;
        },
        { userId: undefined, resourceId: undefined },
      );
    },
    availableActions() {
      const items = this.actions.map((item) => {
        const action = item.apolloMutation ? this.onApolloAction : this.onAbstractAction;
        return {
          ...item,
          text: item.title,
          action,
          extraAttrs: {
            disabled: this.loading,
            title: this.loading ? __('Please wait for the current action to complete') : null,
          },
        };
      });
      return items;
    },
  },
  apollo: {
    $subscribe: {
      // eslint-disable-next-line @gitlab/vue-no-undef-apollo-properties
      aiCompletionResponse: {
        query: aiResponseSubscription,
        // Apollo wants to write the subscription result to the cache, but we have none because we also
        // don't have a query. We only use this subscription as a notification.
        fetchPolicy: fetchPolicies.NO_CACHE,
        variables() {
          return this.subscriptionVariables;
        },
        error(error) {
          this.handleError(error);
          this.afterAction();
        },
        result({ data }) {
          if (data.error) {
            this.handleError(new Error(data.error));
            this.afterAction();
            return;
          }

          // TODO: Remove this null check. Subscriptions no longer start with a null payload.
          // https://gitlab.com/gitlab-org/gitlab/-/work_items/629373
          if (data?.aiCompletionResponse?.content) {
            this.insertResponse(data.aiCompletionResponse.content);
            this.loading = false;
          }
        },
        skip() {
          return !this.loading;
        },
      },
    },
  },
  methods: {
    insertResponse(response) {
      if (response) {
        const event = this.method ? EVENTS[this.method] : 'input';
        this.$emit(event, response);
      }
    },
    beforeAction(item) {
      if (this.loading) {
        return false;
      }

      this.method = item.method;

      this.errorAlert?.dismiss();

      this.loading = true;
      return true;
    },
    afterAction() {
      this.loading = false;
    },
    onAbstractAction(item) {
      if (!this.beforeAction(item)) return;
      item
        .handler()
        .then((response) => {
          this.insertResponse(response, item);
        })
        .catch(this.handleError)
        .finally(this.afterAction);
    },
    onApolloAction(item) {
      if (!this.beforeAction(item)) return;
      this.$apollo
        .mutate(item.apolloMutation())
        .then(({ data: { aiAction } }) => {
          if (aiAction.errors.length > 0) {
            this.handleError(new Error(aiAction.errors));
            // do not move this to the `finally` callback
            // this mutation only launches a subscription
            // so we only need to trigger this on error
            this.afterAction();
          }
        })
        .catch((error) => {
          this.handleError(error);
          this.afterAction();
        });
    },
    handleError(error) {
      const alertOptions = error ? { captureError: true, error } : {};
      this.errorAlert = createAlert({
        message: error ? error.message : __('Something went wrong'),
        ...alertOptions,
      });
    },
  },
};
</script>

<template>
  <gl-disclosure-dropdown
    :items="availableActions"
    placement="bottom-start"
    class="comment-template-dropdown"
    no-caret
  >
    <template #toggle>
      <gl-button
        v-gl-tooltip
        :title="__('GitLab Duo')"
        :aria-label="__('GitLab Duo')"
        category="tertiary"
        size="small"
        class="gl-mr-2 !gl-px-2"
      >
        <gl-loading-icon v-if="loading" />
        <gl-icon v-else name="tanuki-ai" />
      </gl-button>
    </template>
    <template #list-item="{ item }">
      <div class="js-comment-template-content gl-flex">
        <gl-icon v-if="item.icon" :name="item.icon" class="gl-mr-3" />
        <div :class="{ 'gl-text-sm': !item.icon }">
          <component :is="item.icon ? 'span' : 'strong'">{{ item.title }}</component>
          <template v-if="item.description"
            ><br /><span>{{ item.description }}</span></template
          >
        </div>
      </div>
    </template>
  </gl-disclosure-dropdown>
</template>
