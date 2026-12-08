<script>
import { InternalEvents } from '~/tracking';
import {
  ARTIFACT_VERSIONS_ROUTE_NAME,
  MANIFEST_DETAIL_ROUTE_NAME,
  REPOSITORIES_LIST_ROUTE_NAME,
  REPOSITORY_DETAIL_ROUTE_NAME,
  VERSION_DETAIL_ROUTE_NAME,
} from '../constants';
import { buildDocumentTitle } from '../utils';
import RegistryReadOnlyAlert from '../components/registry_read_only_alert.vue';

const REPOSITORY_PAGE_TYPES = {
  [REPOSITORY_DETAIL_ROUTE_NAME]: 'repository',
  [ARTIFACT_VERSIONS_ROUTE_NAME]: 'package',
  [VERSION_DETAIL_ROUTE_NAME]: 'version',
  [MANIFEST_DETAIL_ROUTE_NAME]: 'manifest',
};

export default {
  name: 'ArtifactRegistryRepositoriesApp',
  components: {
    RegistryReadOnlyAlert,
  },
  mixins: [InternalEvents.mixin()],
  inject: {
    registryStatus: { default: null },
  },
  props: {
    gitlabComSubscriptions: {
      type: Boolean,
      required: false,
      default: false,
    },
    supportUrl: {
      type: String,
      required: true,
    },
    subscriptionsUrl: {
      type: String,
      required: true,
    },
  },
  data() {
    return {
      baseTitle: document.title,
    };
  },
  computed: {
    documentTitle() {
      return buildDocumentTitle(this.$route, this.baseTitle);
    },
  },
  watch: {
    // Move focus to the new view so it is perceivable.
    // Watch the path, not the query: filter, sort, and paging update the view in place,
    // where moving focus would interrupt the list's announcement and no new page opens.
    '$route.path': [
      function focusView() {
        this.$refs.view?.focus();
      },
      { handler: 'trackPageView', immediate: true },
    ],
    // The shell owns the title because a route can be named by something that resolves
    // after the navigation that opened it, which a router hook fires too early to see.
    documentTitle: {
      immediate: true,
      handler(title) {
        document.title = title;
      },
    },
  },
  methods: {
    trackPageView() {
      const { name } = this.$route;

      if (name === REPOSITORIES_LIST_ROUTE_NAME) {
        this.trackEvent('view_artifact_registry_repository_list');
      } else if (REPOSITORY_PAGE_TYPES[name]) {
        this.trackEvent('view_artifact_registry_repository', {
          label: REPOSITORY_PAGE_TYPES[name],
        });
      }
    },
  },
};
</script>

<template>
  <div>
    <registry-read-only-alert
      :registry-status="registryStatus"
      :gitlab-com-subscriptions="gitlabComSubscriptions"
      :subscriptions-url="subscriptionsUrl"
      :support-url="supportUrl"
    />
    <div ref="view" tabindex="-1" data-testid="repositories-shell">
      <router-view />
    </div>
  </div>
</template>
