<script>
import { GlButton, GlSkeletonLoader } from '@gitlab/ui';
import TimeAgo from '~/vue_shared/components/time_ago_tooltip.vue';
import { SHORT_DATE_FORMAT_WITH_TIME } from '~/vue_shared/constants';
import { projectJobPath } from '~/lib/utils/path_helpers/project';
import CrudComponent from '~/vue_shared/components/crud_component.vue';

export default {
  name: 'PagesLiveBlock',
  components: {
    GlButton,
    GlSkeletonLoader,
    TimeAgo,
    CrudComponent,
  },
  static: {
    SHORT_DATE_FORMAT_WITH_TIME,
  },
  inject: ['projectFullPath', 'primaryDomain'],
  props: {
    deployment: {
      type: Object,
      required: false,
      default: () => ({}),
    },
    isLoading: {
      type: Boolean,
      required: true,
    },
  },
  computed: {
    domainName() {
      return this.primaryDomain || this.deployment.url;
    },
    ciBuildUrl() {
      return projectJobPath(this.projectFullPath, this.deployment.ciBuildId);
    },
  },
};
</script>

<template>
  <crud-component header-class="gl-rounded-lg gl-border-b-0 gl-gap-y-3" body-class="gl-hidden">
    <template v-if="isLoading" #title>
      <gl-skeleton-loader v-if="isLoading" :width="400" :lines="2" />
    </template>
    <template v-else #title>
      <span data-testid="live-heading">
        {{ s__('Pages|Your Pages site is live at') }}
        <a
          v-if="deployment.active"
          :href="domainName"
          target="_blank"
          data-testid="live-heading-link"
        >
          {{ domainName }}
        </a>
        <span v-else class="gl-text-subtle">
          {{ domainName }}
        </span>
        🎉
      </span>
    </template>

    <template v-if="!isLoading" #description>
      <template v-if="deployment.ciBuildId">
        {{ s__('Pages|Deploy job') }}
        <a :href="ciBuildUrl" data-testid="deploy-job-number">{{ deployment.ciBuildId }}</a>
      </template>

      <template v-if="deployment.updatedAt">
        <span aria-hidden="true">·</span>
        {{ s__('Pages|Last updated') }}
        <time-ago :time="deployment.updatedAt" data-testid="last-updated-date" />
      </template>
    </template>

    <template v-if="!isLoading" #actions>
      <gl-button
        icon="external-link"
        :href="domainName"
        target="_blank"
        data-testid="visit-site-url"
      >
        {{ s__('Pages|Visit site') }}
      </gl-button>
    </template>
  </crud-component>
</template>
