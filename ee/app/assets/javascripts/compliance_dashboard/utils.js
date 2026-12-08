import { isEqual } from 'lodash-es';
import { convertToGraphQLId, getIdFromGraphQLId } from '~/graphql_shared/utils';
import {
  FRAMEWORKS_FILTER_TYPE_FRAMEWORK,
  FRAMEWORKS_FILTER_TYPE_PROJECT,
  FRAMEWORKS_FILTER_TYPE_GROUP,
  FRAMEWORKS_FILTER_TYPE_PROJECT_STATUS,
  DEFAULT_PROJECT_STATUS,
  PROJECT_STATUS_ALL,
  GRAPHQL_FRAMEWORK_TYPE,
  UNKNOWN_CONTROL_LABEL,
} from './constants';

export const isTopLevelGroup = (groupPath, rootPath) => groupPath === rootPath;

export const isInheritedFramework = (framework, currentNamespaceId) => {
  if (!framework || !currentNamespaceId) {
    return false;
  }

  const frameworkNamespaceId = framework.namespace?.id ?? framework.namespaceId;

  if (frameworkNamespaceId) {
    return getIdFromGraphQLId(frameworkNamespaceId) !== getIdFromGraphQLId(currentNamespaceId);
  }

  return framework.namespace === null;
};

export const convertFrameworkIdToGraphQl = (frameworId) =>
  convertToGraphQLId(GRAPHQL_FRAMEWORK_TYPE, frameworId);

export function mapFiltersToGraphQLVariables(filters) {
  return filters.reduce((result, filter) => {
    const { type, value } = filter;
    const updatedResult = { ...result };

    if (type === FRAMEWORKS_FILTER_TYPE_PROJECT) {
      updatedResult.project = value.data;
    } else if (type === FRAMEWORKS_FILTER_TYPE_GROUP) {
      updatedResult.groupPath = value.data;
    } else if (type === FRAMEWORKS_FILTER_TYPE_FRAMEWORK) {
      if (value.operator === '!=') {
        updatedResult.frameworksNot = [...(updatedResult.frameworksNot || []), value.data];
      } else {
        updatedResult.frameworks = [...(updatedResult.frameworks || []), value.data];
      }
    }

    return updatedResult;
  }, {});
}

export function mapFiltersToUrlParams(filters) {
  const normalizedFilters = mapFiltersToGraphQLVariables(filters);
  const urlParams = {};

  if (normalizedFilters.project) {
    urlParams.project = normalizedFilters.project;
  }

  if (normalizedFilters.groupPath) {
    urlParams.group = normalizedFilters.groupPath;
  }

  const projectStatusFilter = filters.find(
    (filter) => filter.type === FRAMEWORKS_FILTER_TYPE_PROJECT_STATUS,
  );
  const projectStatus = projectStatusFilter?.value.data ?? PROJECT_STATUS_ALL;

  // The default status is implied by an absent param; anything else, including
  // a cleared token (= all projects), has to be spelled out so a reload keeps it.
  if (projectStatus !== DEFAULT_PROJECT_STATUS) {
    urlParams.project_status = projectStatus;
  }

  if (normalizedFilters.frameworks?.length > 0) {
    urlParams['framework[]'] = normalizedFilters.frameworks;
  }

  if (normalizedFilters.frameworksNot?.length > 0) {
    urlParams['not[framework][]'] = normalizedFilters.frameworksNot;
  }

  return urlParams;
}

export function mapQueryToFilters(queryParams) {
  const filters = [];
  const { project, group } = queryParams;
  const frameworks = queryParams['framework[]'];
  const notFrameworks = queryParams['not[framework][]'];
  const projectStatus = queryParams.project_status;

  const getFrameworkFilters = (params, operator) => {
    const frameworksArray = Array.isArray(params) ? params : [params];
    frameworksArray.forEach((framework) => {
      filters.push({
        type: FRAMEWORKS_FILTER_TYPE_FRAMEWORK,
        value: { data: framework, operator },
      });
    });
  };

  if (frameworks) {
    getFrameworkFilters(frameworks, '=');
  }

  if (notFrameworks) {
    getFrameworkFilters(notFrameworks, '!=');
  }

  if (project) {
    filters.push({
      type: FRAMEWORKS_FILTER_TYPE_PROJECT,
      value: { data: project, operator: 'matches' },
    });
  }

  if (group) {
    filters.push({
      type: FRAMEWORKS_FILTER_TYPE_GROUP,
      value: { data: group, operator: 'matches' },
    });
  }

  if (projectStatus && projectStatus !== PROJECT_STATUS_ALL) {
    filters.push({
      type: FRAMEWORKS_FILTER_TYPE_PROJECT_STATUS,
      value: { data: projectStatus, operator: '=' },
    });
  }

  return filters;
}

function hasProjectStatusFilter(filters) {
  return filters.some((filter) => filter.type === FRAMEWORKS_FILTER_TYPE_PROJECT_STATUS);
}

export function withDefaultProjectStatus(filters) {
  if (hasProjectStatusFilter(filters)) {
    return filters;
  }

  return [
    ...filters,
    {
      type: FRAMEWORKS_FILTER_TYPE_PROJECT_STATUS,
      value: { data: DEFAULT_PROJECT_STATUS, operator: '=' },
    },
  ];
}

export const checkFilterForChange = ({
  currentFilters = {},
  newFilters = {},
  filterKeys = ['project', 'framework[]', 'not[framework][]', 'group', 'project_status'],
}) => {
  return filterKeys.some((key) => !isEqual(currentFilters[key], newFilters[key]));
};

export const checkGraphQLFilterForChange = ({ currentFilters = {}, newFilters = {} }) => {
  const filterKeys = [
    FRAMEWORKS_FILTER_TYPE_PROJECT,
    'frameworks',
    'frameworksNot',
    FRAMEWORKS_FILTER_TYPE_GROUP,
    'groupPath',
  ];

  return checkFilterForChange({ currentFilters, newFilters, filterKeys });
};

export function mapStandardsAdherenceQueryToFilters(filters) {
  const filterParams = {};

  const checkSearch = filters?.find((filter) => filter.type === 'check');
  filterParams.checkName = checkSearch?.value?.data ?? undefined;

  const standardSearch = filters?.find((filter) => filter.type === 'standard');
  filterParams.standard = standardSearch?.value?.data ?? undefined;

  const projectIdsSearch = filters?.find((filter) => filter.type === 'project');
  filterParams.projectIds = projectIdsSearch?.value?.data ?? undefined;

  return filterParams;
}

export const mergeAdditionalPolicies = (framework, additional) => {
  if (!additional) return framework;
  return {
    ...framework,
    securityPolicies: {
      nodes: [...framework.securityPolicies.nodes, ...additional.nodes],
      pageInfo: additional.pageInfo,
    },
  };
};

export const getPolicyUrl = (policy, groupPath, groupSecurityPoliciesPath) => {
  const fullPath = policy.source?.namespace?.fullPath;
  if (!fullPath) return groupSecurityPoliciesPath;
  if (fullPath !== groupPath || !groupSecurityPoliciesPath) {
    // eslint-disable-next-line @gitlab/no-hardcoded-urls
    return `/groups/${fullPath}/-/security/policies`;
  }
  // eslint-disable-next-line @gitlab/no-hardcoded-urls
  return `${groupSecurityPoliciesPath}/${policy.name}/edit?type=${policy.type}`;
};

export const isGraphqlFieldMissingError = (error, field) => {
  return Boolean(
    error?.graphQLErrors?.some((e) =>
      e?.message?.startsWith(`Field '${field}' doesn't exist on type`),
    ),
  );
};

export const getControls = (requirementControlNodes, complianceRequirementControls) => {
  if (!requirementControlNodes?.length) {
    return [];
  }
  try {
    return requirementControlNodes
      .map((control) => {
        if (!['internal', 'external'].includes(control.controlType)) {
          return null;
        }
        const matchingGitLabControl = complianceRequirementControls.find(
          (gitLabControl) => gitLabControl.id === control.name,
        );
        return {
          ...control,
          displayValue:
            control.controlType === 'external'
              ? control.externalControlName
              : matchingGitLabControl?.name || UNKNOWN_CONTROL_LABEL,
        };
      })
      .filter(Boolean);
  } catch (error) {
    return [];
  }
};
