<script>
import { defineAsyncComponent } from 'vue';

import { GITLAB_COM_BASE_PATH } from '~/jira_connect/subscriptions/constants';
import SubscriptionsList from '../../components/subscriptions_list.vue';

export default {
  name: 'SignInGitlabCom',
  components: {
    SubscriptionsList,
    SignInOauthButton: defineAsyncComponent(
      () => import('../../components/sign_in_oauth_button.vue'),
    ),
  },
  props: {
    hasSubscriptions: {
      type: Boolean,
      required: true,
    },
  },
  emits: ['error', 'sign-in-oauth'],
  GITLAB_COM_BASE_PATH,
  methods: {
    onSignInError() {
      this.$emit('error');
    },
  },
};
</script>

<template>
  <div>
    <h2 class="gl-mb-7 gl-text-center">{{ s__('JiraConnect|GitLab for Jira Configuration') }}</h2>
    <div v-if="hasSubscriptions">
      <div class="gl-mb-3 gl-flex gl-justify-end">
        <sign-in-oauth-button
          :gitlab-base-path="$options.GITLAB_COM_BASE_PATH"
          @sign-in="$emit('sign-in-oauth', $event)"
          @error="onSignInError"
        >
          {{ s__('JiraConnect|Sign in to link groups') }}
        </sign-in-oauth-button>
      </div>

      <subscriptions-list />
    </div>
    <div v-else class="gl-text-center">
      <p class="gl-mb-7">{{ s__('JiraConnect|Sign in to GitLab to get started.') }}</p>
      <sign-in-oauth-button
        :gitlab-base-path="$options.GITLAB_COM_BASE_PATH"
        @sign-in="$emit('sign-in-oauth', $event)"
        @error="onSignInError"
      />
    </div>
  </div>
</template>
