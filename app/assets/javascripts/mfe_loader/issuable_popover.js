import Vue from 'vue';
import VueApollo from 'vue-apollo';
import createDefaultClient from '~/lib/graphql';
import { handleIssuablePopoverMount } from '~/issuable/popover';
import { unmountVueApp } from '~/lib/utils/vue3compat/init_vue_app';

let apolloProvider;

/**
 * Mounts a reference popover for a micro-frontend remote, with this page's Vue and Apollo
 * client. Takes the options of `handleIssuablePopoverMount` and returns its `cancel`.
 *
 * `onMount` receives a function that tears the popover down, not its app root: only this
 * page's `unmountVueApp` can unmount an app this page's Vue created.
 */
export const mountIssuablePopover = ({ onMount, ...options }) => {
  if (!apolloProvider) {
    Vue.use(VueApollo);
    apolloProvider = new VueApollo({ defaultClient: createDefaultClient() });
  }

  return handleIssuablePopoverMount({
    ...options,
    apolloProvider,
    onMount: (popover) => onMount?.(() => unmountVueApp(popover)),
  });
};
