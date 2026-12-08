<script>
import { GlCard, GlIcon, GlLink, GlLoadingIcon, GlSprintf, GlTruncateText } from '@gitlab/ui';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import { joinPaths } from '~/lib/utils/url_utility';
import TimeAgoTooltip from '~/vue_shared/components/time_ago_tooltip.vue';
import aiCatalogSkillContentQuery from '../graphql/queries/ai_catalog_skill_content.query.graphql';
import { getByVersionKey } from '../utils';
import AiCatalogItemField from './ai_catalog_item_field.vue';

const SHORT_SHA_LENGTH = 8;

export default {
  name: 'AiCatalogSkillDetails',
  components: {
    AiCatalogItemField,
    GlCard,
    GlIcon,
    GlLink,
    GlLoadingIcon,
    GlSprintf,
    GlTruncateText,
    TimeAgoTooltip,
  },
  props: {
    item: {
      type: Object,
      required: true,
    },
    versionKey: {
      type: String,
      required: true,
    },
  },
  data() {
    return {
      skillContent: null,
      hasError: false,
      selectedPath: null,
      collapsedFolders: [],
    };
  },
  apollo: {
    skillContent: {
      query: aiCatalogSkillContentQuery,
      skip() {
        return !this.projectPath || !this.version.path || !this.version.commitSha;
      },
      variables() {
        return {
          projectPath: this.projectPath,
          path: this.activePath,
          directory: this.item.directory,
          ref: this.version.commitSha,
        };
      },
      update(data) {
        const repository = data?.project?.repository;
        const prefix = `${this.item.directory}/`;
        const files = (repository?.paginatedTree?.nodes?.[0]?.blobs?.nodes ?? []).map((blob) => {
          const relativePath = blob.path.replace(prefix, '');
          const separator = relativePath.lastIndexOf('/');

          return {
            ...blob,
            folder: separator === -1 ? null : relativePath.slice(0, separator),
          };
        });

        return {
          selectedFile: repository?.blobs?.nodes?.[0] ?? null,
          commit: repository?.commit ?? null,
          files,
        };
      },
      error(error) {
        this.hasError = true;
        Sentry.captureException(error);
      },
    },
  },
  computed: {
    version() {
      return getByVersionKey(this.item, this.versionKey) ?? {};
    },
    projectPath() {
      return this.item.project?.fullPath;
    },
    isLoading() {
      return this.$apollo.queries.skillContent.loading;
    },
    activePath() {
      return this.selectedPath ?? this.version.path;
    },
    selectedFile() {
      return this.skillContent?.selectedFile ?? null;
    },
    commit() {
      return this.skillContent?.commit ?? null;
    },
    files() {
      return this.skillContent?.files ?? [];
    },
    skillFileEntry() {
      return this.files.find((file) => file.path === this.version.path) ?? null;
    },
    folders() {
      const byName = (a, b) => a.name.localeCompare(b.name);
      const folderNames = [...new Set(this.files.map((file) => file.folder).filter(Boolean))];

      return folderNames.sort().map((name) => ({
        name,
        files: this.files.filter((file) => file.folder === name).sort(byName),
      }));
    },
    rootFiles() {
      return this.files.filter((file) => !file.folder).sort((a, b) => a.name.localeCompare(b.name));
    },
    shortCommitSha() {
      return this.version.commitSha?.slice(0, SHORT_SHA_LENGTH);
    },
    branchPath() {
      if (!this.item.project?.webPath || !this.version.gitRef) return null;

      return joinPaths(this.item.project.webPath, '-', 'tree', this.version.gitRef);
    },
  },
  methods: {
    isFolderOpen(folder) {
      return !this.collapsedFolders.includes(folder.name);
    },
    toggleFolder(folder) {
      this.collapsedFolders = this.isFolderOpen(folder)
        ? [...this.collapsedFolders, folder.name]
        : this.collapsedFolders.filter((name) => name !== folder.name);
    },
    selectFile(file) {
      const isRetry = this.hasError && file.path === this.activePath;

      this.hasError = false;
      if (isRetry) {
        this.$apollo.queries.skillContent.refetch();
      } else {
        this.selectedPath = file.path;
      }
    },
    fileButtonClasses(file) {
      return [
        'gl-flex gl-items-center gl-gap-2 gl-rounded-base gl-border-0 gl-py-1 gl-pr-3 gl-text-left',
        file.path === this.activePath ? 'gl-bg-strong' : 'gl-bg-transparent hover:gl-bg-subtle',
      ];
    },
  },
  truncateTextToggleButtonProps: {
    class: 'gl-font-regular',
  },
};
</script>

<template>
  <div>
    <h2 class="gl-heading-3 gl-mt-0 gl-font-semibold">
      {{ s__('AICatalog|Skill configuration') }}
    </h2>
    <div class="gl-flex gl-flex-col gl-gap-7">
      <gl-card data-testid="skill-source-card">
        <template #header>{{ __('Source') }}</template>
        <dl class="gl-m-0 gl-flex gl-flex-col gl-gap-4">
          <ai-catalog-item-field :title="__('File path')" data-testid="skill-path-field">
            <gl-link v-if="skillFileEntry" :href="skillFileEntry.webPath"
              >{{ version.path }} <gl-icon name="external-link" :size="12"
            /></gl-link>
            <template v-else>{{ version.path }}</template>
          </ai-catalog-item-field>
          <ai-catalog-item-field
            v-if="commit"
            :title="__('Last commit')"
            data-testid="skill-commit-field"
          >
            <span class="gl-block">{{ commit.title }}</span>
            <span class="gl-text-subtle">
              <gl-sprintf :message="s__('AICatalog|%{sha} on %{branch} by %{author}, %{time}')">
                <template #sha>
                  <gl-link :href="commit.webPath" class="gl-font-monospace">{{
                    shortCommitSha
                  }}</gl-link>
                </template>
                <template #branch>
                  <gl-icon name="branch" variant="subtle" />
                  <gl-link v-if="branchPath" :href="branchPath">{{ version.gitRef }}</gl-link>
                  <template v-else>{{ version.gitRef }}</template>
                </template>
                <template #author>{{ version.authorName }}</template>
                <template #time><time-ago-tooltip :time="commit.authoredDate" /></template>
              </gl-sprintf>
            </span>
          </ai-catalog-item-field>
        </dl>
      </gl-card>

      <gl-card data-testid="skill-files-card">
        <template #header>{{ s__('AICatalog|Skill files') }}</template>
        <div class="gl-flex gl-flex-col gl-items-start gl-gap-5 @md/panel:gl-flex-row">
          <nav
            v-if="files.length"
            :aria-label="s__('AICatalog|Skill files')"
            class="gl-border gl-flex gl-w-full gl-shrink-0 gl-flex-col gl-gap-1 gl-rounded-lg gl-p-3 @md/panel:gl-w-1/3"
            data-testid="skill-file-list"
          >
            <template v-for="folder in folders">
              <button
                :key="`folder-${folder.name}`"
                type="button"
                :aria-expanded="String(isFolderOpen(folder))"
                class="gl-flex gl-items-center gl-gap-2 gl-rounded-base gl-border-0 gl-bg-transparent gl-px-3 gl-py-1 gl-text-left hover:gl-bg-subtle"
                data-testid="skill-folder"
                @click="toggleFolder(folder)"
              >
                <gl-icon
                  :name="isFolderOpen(folder) ? 'folder-open' : 'folder'"
                  variant="subtle"
                  class="gl-shrink-0"
                />
                <span class="gl-min-w-0 gl-break-anywhere">{{ folder.name }}</span>
              </button>
              <template v-if="isFolderOpen(folder)">
                <button
                  v-for="file in folder.files"
                  :key="file.path"
                  type="button"
                  :aria-current="String(file.path === activePath)"
                  :class="fileButtonClasses(file)"
                  class="gl-pl-7"
                  data-testid="skill-file"
                  @click="selectFile(file)"
                >
                  <gl-icon name="doc-text" variant="subtle" class="gl-shrink-0" />
                  <span class="gl-min-w-0 gl-break-anywhere">{{ file.name }}</span>
                </button>
              </template>
            </template>
            <button
              v-for="file in rootFiles"
              :key="file.path"
              type="button"
              :aria-current="String(file.path === activePath)"
              :class="fileButtonClasses(file)"
              class="gl-pl-3"
              data-testid="skill-file"
              @click="selectFile(file)"
            >
              <gl-icon name="doc-text" variant="subtle" class="gl-shrink-0" />
              <span class="gl-min-w-0 gl-break-anywhere">{{ file.name }}</span>
            </button>
          </nav>
          <div class="gl-w-full gl-min-w-0 gl-grow" data-testid="skill-content">
            <gl-loading-icon v-if="isLoading" size="lg" class="gl-my-5" />
            <p v-else-if="hasError" class="gl-mb-0 gl-text-subtle" data-testid="skill-files-error">
              {{ s__('AICatalog|Could not load the skill files.') }}
            </p>
            <pre
              v-else-if="selectedFile?.rawTextBlob"
              class="gl-mb-0 gl-whitespace-pre-wrap"
            ><gl-truncate-text
              :lines="20"
              :show-more-text="__('Show more')"
              :show-less-text="__('Show less')"
              :toggle-button-props="$options.truncateTextToggleButtonProps"
              class="gl-flex gl-flex-col gl-items-start gl-gap-3"
            >{{ selectedFile.rawTextBlob }}</gl-truncate-text></pre>
          </div>
        </div>
      </gl-card>
    </div>
  </div>
</template>
