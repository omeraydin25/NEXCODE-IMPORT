import Visibility from 'visibilityjs';
import { isEmpty } from 'lodash-es';
import { defineStore } from 'pinia';
import { createAlert } from '~/alert';
import axios from '~/lib/utils/axios_utils';
import { convertObjectPropsToCamelCase } from '~/lib/utils/common_utils';
import { HTTP_STATUS_TOO_MANY_REQUESTS } from '~/lib/utils/http_status';
import Poll from '~/lib/utils/poll';
import { capitalizeFirstCharacter } from '~/lib/utils/text_utility';
import { visitUrl, objectToQuery } from '~/lib/utils/url_utility';
import { s__, sprintf } from '~/locale';
import { STATUSES, PROVIDERS, BITBUCKET_SERVER_PAGE_LENGTH } from '../../constants';
import { isProjectImportable, isIncompatible, isImporting } from '../utils';

let eTagPoll;

const hasRedirectInError = (e) => e?.response?.data?.error?.redirect;
const redirectToUrlInError = (e) => visitUrl(e.response.data.error.redirect);
const tooManyRequests = (e) => e.response.status === HTTP_STATUS_TOO_MANY_REQUESTS;
const supportsCursorPagination = (provider) =>
  provider === PROVIDERS.GITHUB || provider === PROVIDERS.BITBUCKET;
const pathWithParams = ({ path, ...params }) => {
  const filteredParams = Object.fromEntries(
    Object.entries(params).filter(([, value]) => value !== ''),
  );
  const queryString = objectToQuery(filteredParams);
  const separator = path.includes('?') ? '&' : '?';
  return queryString ? `${path}${separator}${queryString}` : path;
};

const makeNewIncompatibleProject = (project) => ({
  importSource: { ...project, incompatible: true },
  importedProject: null,
});

const processLegacyEntries = ({ newRepositories, existingRepositories, factory }) => {
  const newEntries = [];
  newRepositories.forEach((project) => {
    const existingProject = existingRepositories.find((p) => p.importSource.id === project.id);
    const importedProjectShape = factory(project);

    if (existingProject) {
      Object.assign(existingProject, importedProjectShape);
    } else {
      newEntries.push(importedProjectShape);
    }
  });
  return newEntries;
};

const getReceivedRepos = (state, repositories) => {
  if (!Array.isArray(repositories)) {
    // Legacy code path, will be removed when all importers will be switched to new pagination format
    // https://gitlab.com/gitlab-org/gitlab/-/issues/27370#note_379034091

    const incompatibleRepos = repositories.incompatibleRepos ?? [];
    const newIncompatibleProjects = processLegacyEntries({
      newRepositories: incompatibleRepos,
      existingRepositories: state.repositories,
      factory: makeNewIncompatibleProject,
    });

    const existingProjectNames = new Set(state.repositories.map((p) => p.importSource.fullName));
    const importedProjects = [...(repositories.importedProjects ?? [])].reverse();
    const matchedProviderLinks = new Set();

    const newProjects = repositories.providerRepos
      .filter((project) => !existingProjectNames.has(project.fullName))
      .map((project) => {
        const importedProject = importedProjects.find(
          (p) => p.providerLink === project.providerLink,
        );

        if (importedProject) {
          matchedProviderLinks.add(importedProject.providerLink);
        }

        return {
          importSource: project,
          importedProject,
        };
      });

    // Include imported projects whose source repo no longer exists on the provider
    // (e.g. deleted during or after import) so failed/completed imports remain visible.
    // Also filter out orphans already present from a previous page load to avoid duplicates.
    const existingImportedProjectIds = new Set(
      state.repositories.map((r) => r.importedProject?.id).filter(Boolean),
    );
    const unmatchedImportedProjects = importedProjects
      .filter(
        (p) => !matchedProviderLinks.has(p.providerLink) && !existingImportedProjectIds.has(p.id),
      )
      .map((importedProject) => ({
        importSource: {
          id: importedProject.id,
          fullName: importedProject.importSource,
          sanitizedName: importedProject.importSource,
          providerLink: importedProject.providerLink,
          target: (importedProject.fullPath ?? '').replace(/^\//, ''),
        },
        importedProject,
      }));

    const pageInfo =
      incompatibleRepos.length === 0 && repositories.providerRepos.length === 0
        ? { ...state.pageInfo, page: state.pageInfo.page - 1 }
        : state.pageInfo;

    return {
      repositories: [
        ...state.repositories,
        ...newProjects,
        ...unmatchedImportedProjects,
        ...newIncompatibleProjects,
      ],
      pageInfo,
    };
  }

  return {
    repositories: [...state.repositories, ...repositories],
    pageInfo:
      repositories.length === 0
        ? { ...state.pageInfo, page: state.pageInfo.page - 1 }
        : state.pageInfo,
  };
};

const getPaginationData = (store, data) => {
  const hasCursors = !isEmpty(data.pageInfo || {});
  let pageInfo;
  let { workspacePagingInfo } = store;

  if (supportsCursorPagination(store.provider) && hasCursors) {
    const { startCursor, endCursor, hasNextPage } = { ...data.pageInfo };
    pageInfo = { ...store.pageInfo, startCursor, endCursor, hasNextPage };

    if (store.provider === PROVIDERS.BITBUCKET && data.workspacePagingInfo) {
      workspacePagingInfo = data.workspacePagingInfo.reduce((acc, info) => {
        acc[info.workspace] = {
          nextPage: info.pageInfo.nextPage,
          hasNextPage: info.pageInfo.hasNextPage,
        };
        return acc;
      }, {});
    }
  } else {
    const nextPage = store.pageInfo.page + 1;
    pageInfo = { ...store.pageInfo, page: nextPage };
  }

  // Only BitBucket Server uses pagination with page length
  if (store.provider === PROVIDERS.BITBUCKET_SERVER) {
    const { providerRepos } = data;
    pageInfo = {
      ...pageInfo,
      hasNextPage:
        providerRepos.length > 0 && providerRepos.length % BITBUCKET_SERVER_PAGE_LENGTH === 0,
    };
  }

  return { pageInfo, workspacePagingInfo };
};

const paginationParams = (store) => {
  if (store.provider === PROVIDERS.BITBUCKET) {
    const workspacesWithNextPage = Object.entries(store.workspacePagingInfo)
      .filter(([, info]) => Boolean(info.hasNextPage))
      .map(([workspace, pageInfo]) => ({
        workspace,
        page_info: {
          next_page: pageInfo.nextPage,
          has_next_page: pageInfo.hasNextPage,
        },
      }));

    if (workspacesWithNextPage.length > 0) {
      return { workspace_paging_info: btoa(JSON.stringify(workspacesWithNextPage)) };
    }

    return {};
  }

  if (supportsCursorPagination(store.provider) && store.pageInfo.endCursor) {
    return { after: store.pageInfo.endCursor };
  }

  const nextPage = store.pageInfo.page + 1;
  return { page: nextPage === 1 ? '' : nextPage.toString() };
};

export const useImportProjects = defineStore('importProjects', {
  state() {
    return {
      provider: '',
      repositories: [],
      customImportTargets: {},
      isLoadingRepos: false,
      ciCdOnly: false,
      filter: {},
      pageInfo: {
        page: 0,
        startCursor: null,
        endCursor: null,
        hasNextPage: false,
      },
      workspacePagingInfo: {},
      defaultTargetNamespace: '',
      canSelectNamespace: false,
      endpoints: {},
    };
  },
  getters: {
    importingRepoCount() {
      return this.repositories.filter((repo) => isImporting(repo)).length;
    },
    isImportingAnyRepo() {
      return this.repositories.some((repo) => isImporting(repo));
    },
    hasIncompatibleRepos() {
      return this.repositories.some((repo) => isIncompatible(repo));
    },
    hasImportableRepos() {
      return this.repositories.some((repo) => isProjectImportable(repo));
    },
    importAllCount() {
      return this.repositories.filter((repo) => isProjectImportable(repo)).length;
    },
    getImportTarget() {
      return (repoId) => {
        if (this.customImportTargets[repoId]) {
          return this.customImportTargets[repoId];
        }

        const repo = this.repositories.find((r) => r.importSource.id === repoId);

        return {
          newName: repo.importSource.sanitizedName,
          targetNamespace: this.defaultTargetNamespace,
        };
      };
    },
  },
  actions: {
    setInitialState(initialState) {
      this.$patch(initialState);
    },
    clearJobsEtagPoll() {
      eTagPoll = null;
    },
    stopJobsPolling() {
      if (eTagPoll) eTagPoll.stop();
    },
    restartJobsPolling() {
      if (eTagPoll) eTagPoll.restart();
    },
    setImportTarget({ repoId, importTarget }) {
      const existingRepo = this.repositories.find((r) => r.importSource.id === repoId);

      if (
        importTarget.targetNamespace === this.defaultTargetNamespace &&
        importTarget.newName === existingRepo.importSource.sanitizedName
      ) {
        const importsCopy = { ...this.customImportTargets };
        delete importsCopy[repoId];
        this.customImportTargets = importsCopy;
      } else {
        this.customImportTargets = {
          ...this.customImportTargets,
          [repoId]: importTarget,
        };
      }
    },
    importAll(config = {}) {
      return Promise.all(
        this.repositories
          .filter((repo) => isProjectImportable(repo))
          .map((r) =>
            this.fetchImport({
              repoId: r.importSource.id,
              optionalStages: config?.optionalStages,
            }),
          ),
      );
    },
    async fetchRepos() {
      this.isLoadingRepos = true;

      const { provider, filter, ciCdOnly } = this;
      const ciCdFilter = ciCdOnly ? { ci_cd_only: ciCdOnly } : {};

      try {
        const { data } = await axios.get(
          pathWithParams({
            path: this.endpoints.reposPath,
            ...filter,
            ...ciCdFilter,
            ...paginationParams(this),
          }),
        );

        const camelData = convertObjectPropsToCamelCase(data, { deep: true });
        const { pageInfo, workspacePagingInfo } = getPaginationData(this, camelData);
        const { repositories, pageInfo: nextPageInfo } = getReceivedRepos(
          { repositories: this.repositories, pageInfo },
          camelData,
        );

        this.workspacePagingInfo = workspacePagingInfo;
        this.repositories = repositories;
        this.pageInfo = nextPageInfo;
        this.isLoadingRepos = false;
      } catch (e) {
        if (hasRedirectInError(e)) {
          redirectToUrlInError(e);
        } else {
          createAlert({
            message: tooManyRequests(e)
              ? sprintf(s__('ImportProjects|%{provider} rate limit exceeded. Try again later'), {
                  provider: capitalizeFirstCharacter(provider),
                })
              : sprintf(s__('ImportProjects|Requesting your %{provider} repositories failed'), {
                  provider,
                }),
          });

          this.isLoadingRepos = false;
        }
      }
    },
    async fetchImport({ repoId, optionalStages }) {
      const importTarget = this.getImportTarget(repoId);
      const existingRepo = this.repositories.find((r) => r.importSource.id === repoId);
      existingRepo.importedProject = {
        importStatus: STATUSES.SCHEDULING,
        fullPath: `/${importTarget.targetNamespace}/${importTarget.newName}`,
      };

      const { newName, targetNamespace } = importTarget;
      try {
        const { data } = await axios.post(this.endpoints.importPath, {
          repo_id: repoId,
          ci_cd_only: this.ciCdOnly,
          new_name: newName,
          target_namespace: targetNamespace,
          ...(Object.keys(optionalStages).length ? { optional_stages: optionalStages } : {}),
        });

        existingRepo.importedProject = convertObjectPropsToCamelCase(data, { deep: true });
      } catch (e) {
        if (hasRedirectInError(e)) {
          redirectToUrlInError(e);
          return;
        }

        const serverErrorMessage = e?.response?.data?.errors;
        const alertMessage = serverErrorMessage
          ? sprintf(
              s__('ImportProjects|Importing the project failed: %{reason}'),
              {
                reason: serverErrorMessage,
              },
              false,
            )
          : s__('ImportProjects|Importing the project failed');

        createAlert({
          message: alertMessage,
        });

        existingRepo.importedProject.importStatus = STATUSES.FAILED;
      }
    },
    async cancelImport({ repoId }) {
      const existingRepo = this.repositories.find((r) => r.importSource.id === repoId);

      if (!existingRepo?.importedProject) {
        throw new Error(`Attempting to cancel project which is not started: ${repoId}`);
      }

      const { id } = existingRepo.importedProject;

      try {
        await axios.post(this.endpoints.cancelPath, {
          project_id: id,
        });

        existingRepo.importedProject.importStatus = STATUSES.CANCELED;
      } catch (e) {
        const serverErrorMessage = e?.response?.data?.errors;
        const alertMessage = serverErrorMessage
          ? sprintf(
              s__('ImportProjects|Cancelling project import failed: %{reason}'),
              {
                reason: serverErrorMessage,
              },
              false,
            )
          : s__('ImportProjects|Cancelling project import failed');

        createAlert({
          message: alertMessage,
        });
      }
    },
    fetchJobs() {
      if (eTagPoll) {
        this.stopJobsPolling();
        this.clearJobsEtagPoll();
      }

      eTagPoll = new Poll({
        resource: {
          fetchJobs: () =>
            axios.get(pathWithParams({ path: this.endpoints.jobsPath, ...this.filter })),
        },
        method: 'fetchJobs',
        successCallback: ({ data }) => {
          convertObjectPropsToCamelCase(data, { deep: true }).forEach((updatedProject) => {
            const repo = this.repositories.find((p) => p.importedProject?.id === updatedProject.id);
            if (repo?.importedProject) {
              repo.importedProject = {
                ...repo.importedProject,
                stats: updatedProject.stats,
                importStatus: updatedProject.importStatus,
              };
            }
          });
        },
        errorCallback: (e) => {
          if (hasRedirectInError(e)) {
            redirectToUrlInError(e);
          } else {
            createAlert({
              message: s__(
                'ImportProjects|Update of imported projects with realtime changes failed',
              ),
            });
          }
        },
      });

      if (!Visibility.hidden()) {
        eTagPoll.makeRequest();
      }

      Visibility.change(() => {
        if (!Visibility.hidden()) {
          this.restartJobsPolling();
        } else {
          this.stopJobsPolling();
        }
      });
    },
    setFilter(filter) {
      this.filter = { ...this.filter, ...filter };
      this.repositories = [];
      this.pageInfo = {
        page: 0,
        startCursor: null,
        endCursor: null,
        hasNextPage: true,
      };
      this.workspacePagingInfo = {};

      return this.fetchRepos();
    },
  },
});
