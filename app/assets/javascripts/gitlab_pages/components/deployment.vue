<script>
import { GlIcon, GlButton, GlBadge, GlTooltipDirective } from '@gitlab/ui';
import NumberToHumanSize from '~/vue_shared/components/number_to_human_size/number_to_human_size.vue';
import UserDate from '~/vue_shared/components/user_date.vue';
import TimeAgo from '~/vue_shared/components/time_ago_tooltip.vue';
import { SHORT_DATE_FORMAT_WITH_TIME } from '~/vue_shared/constants';
import { s__ } from '~/locale';
import { projectJobPath } from '~/lib/utils/path_helpers/project';
import deletePagesDeploymentMutation from '../queries/delete_pages_deployment.mutation.graphql';
import restorePagesDeploymentMutation from '../queries/restore_pages_deployment.mutation.graphql';

export default {
  name: 'PrimaryDeployment',
  components: {
    UserDate,
    NumberToHumanSize,
    GlIcon,
    GlButton,
    GlBadge,
    TimeAgo,
  },
  directives: {
    GlTooltip: GlTooltipDirective,
  },
  static: {
    SHORT_DATE_FORMAT_WITH_TIME,
  },
  inject: ['projectFullPath'],
  props: {
    deployment: {
      type: Object,
      required: true,
    },
  },
  emits: ['error'],
  data() {
    return {
      hasError: false,
      deleteInProgress: false,
      restoreInProgress: false,
      detailContainerHeight: 0,
    };
  },
  computed: {
    ciBuildUrl() {
      return projectJobPath(this.projectFullPath, this.deployment.ciBuildId);
    },
    formattedRootDirectory() {
      return `/${this.deployment.rootDirectory || 'public'}`;
    },
  },
  mounted() {
    this.calculateDetailHeight();
  },
  methods: {
    calculateDetailHeight() {
      this.detailContainerHeight = this.$refs.details?.scrollHeight;
    },
    async deleteDeployment() {
      this.hasError = false;
      this.deleteInProgress = true;
      try {
        await this.$apollo.mutate({
          mutation: deletePagesDeploymentMutation,
          variables: {
            deploymentId: this.deployment.id,
          },
        });
      } catch (error) {
        this.hasError = true;
        this.$emit('error', {
          id: this.deployment.id,
          message: s__(
            'Pages|An error occurred while deleting the deployment. Check your connection and try again.',
          ),
        });
      } finally {
        this.deleteInProgress = false;
        await this.$nextTick();
        this.calculateDetailHeight();
      }
    },
    async restoreDeployment() {
      this.hasError = false;
      this.restoreInProgress = true;
      try {
        await this.$apollo.mutate({
          mutation: restorePagesDeploymentMutation,
          variables: {
            deploymentId: this.deployment.id,
          },
        });
      } catch (e) {
        this.hasError = true;
        this.$emit('error', {
          id: this.deployment.id,
          message: s__(
            'Pages|Restoring the deployment failed. The deployment might be permanently deleted.',
          ),
        });
      } finally {
        this.restoreInProgress = false;
        await this.$nextTick();
        this.calculateDetailHeight();
      }
    },
  },
};
</script>

<template>
  <li
    class="!gl-grid gl-grid-cols-[1fr,1fr] gl-gap-2 gl-py-4 @md/panel:gl-grid-cols-[1fr,3fr,2fr] @md/panel:gl-gap-0"
  >
    <div
      class="gl-flex gl-flex-col gl-items-start gl-justify-center gl-gap-2 @md/panel:gl-justify-start"
      data-testid="deployment-state"
    >
      <gl-badge
        v-if="hasError"
        variant="danger"
        size="sm"
        icon="error"
        icon-size="sm"
        data-testid="error-badge"
      >
        {{ s__('Pages|Has error') }}
      </gl-badge>
      <gl-badge
        v-if="deployment.active"
        variant="success"
        size="sm"
        icon="check-circle-filled"
        icon-size="sm"
      >
        {{ s__('Pages|Active') }}
      </gl-badge>
      <gl-badge v-else variant="neutral" size="sm" icon="status-stopped" icon-size="sm">
        {{ s__('Pages|Stopped') }}
      </gl-badge>
    </div>

    <div
      class="gl-col-start-1 gl-row-start-2 gl-flex gl-flex-col gl-gap-2 @md/panel:gl-col-start-2 @md/panel:gl-row-start-1"
    >
      <div data-testid="deployment-url">
        <a
          v-if="deployment.active"
          :href="deployment.url"
          target="_blank"
          class="gl-w-full gl-truncate !gl-text-link"
          @click.stop
        >
          {{ deployment.url }}
        </a>
        <span v-else class="gl-w-full gl-truncate gl-text-subtle">
          {{ deployment.url }}
        </span>
      </div>

      <p v-if="deployment.ciBuildId" class="gl-mb-0" data-testid="deployment-ci-build-id">
        <gl-icon name="deployments" />
        <span class="gl-text-subtle">{{ s__('Pages|Deploy job') }}:</span>
        <a :href="ciBuildUrl" class="!gl-text-link" @click.stop>
          {{ deployment.ciBuildId }}
        </a>
      </p>

      <p class="gl-mb-0 gl-flex gl-items-center gl-gap-2 gl-text-subtle">
        <gl-icon name="folder" />
        <span
          v-gl-tooltip
          :title="s__('Pages|Root directory')"
          data-testid="deployment-root-directory"
          >{{ formattedRootDirectory }}</span
        >
        <span aria-hidden="true">·</span>

        <span data-testid="deployment-file-count"
          >{{ deployment.fileCount }} {{ s__('Pages|Files') }}</span
        >
        <span aria-hidden="true">·</span>

        <span data-testid="deployment-size">
          {{ deployment.sizeLabel }}
          <number-to-human-size :value="deployment.size" />
        </span>
      </p>
    </div>

    <div
      class="gl-col-start-1 gl-row-start-3 gl-mt-3 gl-flex gl-flex-col gl-gap-2 @md/panel:gl-col-start-2 @md/panel:gl-flex-row @md/panel:gl-items-center"
    >
      <p class="gl-mb-0 gl-text-sm gl-text-subtle" data-testid="deployment-created-at">
        {{ s__('Pages|Created') }}
        <time-ago :time="deployment.createdAt" />
      </p>

      <template v-if="deployment.updatedAt">
        <span class="gl-hidden @md/panel:gl-inline" aria-hidden="true">·</span>
        <p class="gl-mb-0 gl-text-sm gl-text-subtle" data-testid="deployment-updated-at">
          {{ s__('Pages|Last updated') }}
          <time-ago :time="deployment.updatedAt" />
        </p>
      </template>
    </div>

    <div
      class="gl-col-start-2 gl-row-start-1 gl-flex gl-flex-col gl-items-end gl-justify-between gl-gap-2 @md/panel:gl-col-start-3"
      data-testid="deployment-details"
    >
      <gl-button
        v-if="deployment.active"
        v-gl-tooltip
        icon="remove"
        category="tertiary"
        :title="s__('Pages|Delete')"
        :loading="deleteInProgress"
        data-testid="deployment-delete"
        @click.stop="deleteDeployment"
      />
      <gl-button
        v-else
        v-gl-tooltip
        icon="redo"
        category="tertiary"
        :title="s__('Pages|Restore')"
        :loading="restoreInProgress"
        data-testid="deployment-restore"
        @click.stop="restoreDeployment"
      />
    </div>

    <div
      class="gl-col-start-1 gl-row-start-4 gl-flex gl-flex-col gl-justify-between gl-gap-2 @md/panel:gl-col-start-3 @md/panel:gl-row-start-3 @md/panel:gl-mt-3 @md/panel:gl-items-end"
    >
      <template v-if="!deployment.active">
        <p class="gl-mb-0 gl-text-sm gl-text-danger">
          {{ s__('Pages|Scheduled for deletion at') }}
          <user-date
            :date="deployment.deletedAt"
            :date-format="$options.static.SHORT_DATE_FORMAT_WITH_TIME"
          />
        </p>
      </template>
      <p v-else class="gl-mb-0 gl-text-sm gl-text-subtle" data-testid="deployment-expires-at">
        <template v-if="deployment.expiresAt">
          {{ s__('Pages|Expires at') }}
          <user-date
            :date="deployment.expiresAt"
            :date-format="$options.static.SHORT_DATE_FORMAT_WITH_TIME"
          />
        </template>
        <template v-else>{{ s__('Pages|Never expires') }}</template>
      </p>
    </div>
  </li>
</template>
