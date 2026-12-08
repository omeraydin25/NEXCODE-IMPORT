<script>
import { defineAsyncComponent } from 'vue';
import {
  GlAlert,
  GlAvatarLabeled,
  GlButton,
  GlKeysetPagination,
  GlLink,
  GlLoadingIcon,
  GlTab,
  GlTabs,
  GlTableLite,
  GlTooltipDirective,
} from '@gitlab/ui';
import { isEmpty, isNumber, sortBy, uniq } from 'lodash-es';
import { __, s__, sprintf } from '~/locale';
import { convertToGraphQLId } from '~/graphql_shared/utils';
import { TYPENAME_PACKAGES_PACKAGE } from '~/graphql_shared/constants';
import { copyToClipboard } from '~/lib/utils/copy_to_clipboard';
import { createAlert } from '~/alert';
import glFeatureFlagsMixin from '~/vue_shared/mixins/gl_feature_flags_mixin';
import getCandidateLatestMetricsQuery from '~/ml/experiment_tracking/graphql/queries/get_candidate_latest_metrics.query.graphql';

export default {
  name: 'CandidateDetail',
  components: {
    GlAlert,
    GlAvatarLabeled,
    GlButton,
    GlKeysetPagination,
    GlLink,
    GlLoadingIcon,
    GlTab,
    GlTabs,
    GlTableLite,
    PackageFiles: defineAsyncComponent(
      () =>
        import('~/packages_and_registries/package_registry/components/details/package_files.vue'),
    ),
  },
  directives: {
    GlTooltip: GlTooltipDirective,
  },
  mixins: [glFeatureFlagsMixin()],
  props: {
    candidate: {
      type: Object,
      required: true,
    },
  },
  data() {
    return {
      latestMetrics: null,
      metricsCursors: [],
    };
  },
  apollo: {
    latestMetrics: {
      query: getCandidateLatestMetricsQuery,
      skip() {
        return !this.paginatedMetrics;
      },
      variables() {
        return { id: this.info.gid, after: this.metricsCursors.at(-1) ?? null };
      },
      update(data) {
        return data.mlCandidate?.latestMetrics ?? null;
      },
      error(error) {
        createAlert({
          message: s__('MlExperimentTracking|Failed to load the metrics of the run.'),
          error,
          captureError: true,
        });
      },
    },
  },
  computed: {
    paginatedMetrics() {
      return Boolean(this.glFeatures.mlCandidateMetricsPagination);
    },
    metrics() {
      if (!this.paginatedMetrics) return this.candidate.metrics;

      // `history` is newest first; the table keeps the last value it sees at each step.
      return (this.latestMetrics?.nodes ?? []).flatMap(({ name, history }) =>
        [...history].reverse().map(({ step, value }) => ({ name, step, value })),
      );
    },
    metricsLoading() {
      return this.$apollo.queries.latestMetrics.loading;
    },
    info() {
      return this.candidate.info;
    },
    projectPath() {
      return this.candidate.projectPath;
    },
    packageType() {
      return 'ml_model';
    },
    packageId() {
      if (!this.info?.pathToArtifact) return null;
      return convertToGraphQLId(
        TYPENAME_PACKAGES_PACKAGE,
        // eslint-disable-next-line @gitlab/no-hardcoded-urls -- parsing a server-provided path to extract the package ID segment
        this.info.pathToArtifact.split('/packages/')[1],
      );
    },
    ciJob() {
      return this.info.ciJob;
    },
    hasParameters() {
      return !isEmpty(this.candidate.params);
    },
    hasMetrics() {
      return !isEmpty(this.metrics);
    },
    metricSteps() {
      return sortBy(uniq(this.metrics.map(({ step }) => step).filter(isNumber)));
    },
    metricsTableFields() {
      const rowClass = '!gl-p-3';

      const cssClasses = { thClass: rowClass, tdClass: rowClass };

      const fields = this.metricSteps.map((step) => ({
        key: step.toString(),
        label: sprintf(s__('MlExperimentTracking|Step %{step}'), { step }),
        ...cssClasses,
      }));

      return [{ key: 'name', label: s__('MlExperimentTracking|Metric'), ...cssClasses }, ...fields];
    },
    metricsTableItems() {
      const items = {};
      this.metrics.forEach((metric) => {
        const metricRow = items[metric.name] || { name: metric.name };
        metricRow[metric.step] = metric.value;
        items[metric.name] = metricRow;
      });

      return Object.values(items);
    },
    parameterTableItems() {
      return this.candidate.params.map((param) => ({ name: param.name, value: param.value }));
    },
    parameterTableFields() {
      return [
        { key: 'name', label: __('Name') },
        { key: 'value', label: __('Value') },
      ];
    },
  },
  methods: {
    copyMlflowId() {
      copyToClipboard(this.info.eid);
    },
    nextMetricsPage() {
      this.metricsCursors.push(this.latestMetrics.pageInfo.endCursor);
    },
    previousMetricsPage() {
      this.metricsCursors.pop();
    },
  },
  i18n: {
    copyMessage: __('Copy MLflow run ID'),
  },
};
</script>

<template>
  <div>
    <gl-tabs class="gl-mt-5">
      <gl-tab
        :title="s__('MlExperimentTracking|Details & Metadata')"
        class="gl-pt-3"
        data-testid="details"
      >
        <section>
          <label class="gl-font-bold">{{ s__('MlExperimentTracking|MLflow run ID') }}</label>
          <div
            class="gl-m-0 gl-w-fit gl-rounded-base gl-border-1 gl-border-solid gl-border-gray-500"
          >
            <span class="gl-pl-4 gl-pr-1" data-testid="mlflow-run-id">
              {{ info.eid }}
            </span>
            <gl-button
              v-gl-tooltip
              variant="default"
              category="tertiary"
              size="medium"
              :aria-label="$options.i18n.copyMessage"
              :title="$options.i18n.copyMessage"
              icon="copy-to-clipboard"
              @click="copyMlflowId"
            />
          </div>
          <div
            v-for="item in candidate.metadata"
            :key="item.name"
            class="gl-mt-3"
            data-testid="metadata"
          >
            <h5 class="gl-font-bold">{{ item.name }}</h5>
            <p>{{ item.value }}</p>
          </div>
        </section>
        <section class="gl-pt-3" data-testid="parameters">
          <h4>{{ s__('MlExperimentTracking|Parameters') }}</h4>
          <gl-table-lite
            v-if="hasParameters"
            :items="parameterTableItems"
            :fields="parameterTableFields"
            class="gl-w-100"
            hover
            data-testid="parameters-table"
          />
          <div v-else class="gl-text-subtle">
            {{ s__('MlExperimentTracking|No logged parameters') }}
          </div>
        </section>
        <section data-testid="ci">
          <h4>{{ s__('MlExperimentTracking|CI Info') }}</h4>
          <div v-if="ciJob" class="gl-pt-3">
            <div>
              <h5 class="gl-font-bold">{{ __('Job') }}</h5>
              <gl-link :href="ciJob.path" data-testid="ci-job-path">
                {{ ciJob.name }}
              </gl-link>
            </div>
            <div v-if="ciJob.user" class="gl-pt-3">
              <h5 class="gl-font-bold">{{ s__('MlExperimentTracking|Triggered by') }}</h5>
              <gl-avatar-labeled label="" :size="24" :src="ciJob.user.avatar">
                <gl-link :href="ciJob.user.path">
                  {{ ciJob.user.name }}
                </gl-link>
              </gl-avatar-labeled>
            </div>
            <div v-if="ciJob.mergeRequest" class="gl-pt-3">
              <h5 class="gl-font-bold">{{ __('Merge request') }}</h5>
              <gl-link :href="ciJob.mergeRequest.path">
                !{{ ciJob.mergeRequest.iid }} {{ ciJob.mergeRequest.title }}
              </gl-link>
            </div>
          </div>
          <div v-else class="gl-text-subtle">
            {{ s__('MlExperimentTracking|Run not linked to a CI build') }}
          </div>
        </section>
      </gl-tab>
      <gl-tab
        :title="s__('MlExperimentTracking|Artifacts')"
        class="gl-pt-3"
        data-testid="artifacts"
      >
        <package-files
          v-if="info.pathToArtifact"
          :project-path="projectPath"
          :package-type="packageType"
          :package-id="packageId"
        />
        <div v-else class="gl-text-subtle">
          {{ s__('MlExperimentTracking|No logged artifacts.') }}
        </div>
      </gl-tab>
      <gl-tab
        :title="s__('MlExperimentTracking|Performance')"
        class="gl-pt-3"
        data-testid="metrics"
      >
        <gl-loading-icon
          v-if="metricsLoading"
          size="lg"
          class="gl-mt-5"
          data-testid="metrics-loading-icon"
        />
        <template v-else-if="hasMetrics">
          <gl-alert
            v-if="!paginatedMetrics && candidate.metricsTruncated"
            variant="info"
            :dismissible="false"
            class="gl-mb-3"
            data-testid="metrics-truncated-alert"
          >
            {{
              s__(
                'MlExperimentTracking|This run has more metric values than the page can show. The table shows the most recently logged values.',
              )
            }}
          </gl-alert>
          <div class="gl-overflow-x-auto">
            <gl-table-lite
              :items="metricsTableItems"
              :fields="metricsTableFields"
              class="gl-w-100"
              hover
              data-testid="metrics-table"
            />
          </div>
          <gl-keyset-pagination
            v-if="paginatedMetrics"
            class="gl-mt-3 gl-justify-center"
            :has-next-page="latestMetrics.pageInfo.hasNextPage"
            :has-previous-page="metricsCursors.length > 0"
            @next="nextMetricsPage"
            @prev="previousMetricsPage"
          />
        </template>
        <div v-else class="gl-text-subtle">{{ s__('MlExperimentTracking|No logged metrics') }}</div>
      </gl-tab>
    </gl-tabs>
  </div>
</template>
