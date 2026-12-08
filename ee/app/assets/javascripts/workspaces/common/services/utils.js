import Visibility from 'visibilityjs';
import getProjectsDetailsQuery from '../graphql/queries/get_projects_details.query.graphql';
import {
  WORKSPACE_DESIRED_STATES,
  WORKSPACE_STATES,
  WORKSPACES_LIST_POLL_INTERVAL,
  WORKSPACES_LIST_SETTLED_POLL_INTERVAL,
} from '../constants';

const TRANSITIONAL_STATES = [
  WORKSPACE_STATES.creationRequested,
  WORKSPACE_STATES.starting,
  WORKSPACE_STATES.stopping,
  WORKSPACE_STATES.terminating,
];

const STALLED_STATES = [WORKSPACE_STATES.failed, WORKSPACE_STATES.error, WORKSPACE_STATES.unknown];

const STALLED_STATE_ACTIONS = [
  WORKSPACE_DESIRED_STATES.restartRequested,
  WORKSPACE_DESIRED_STATES.terminated,
];

export const isWorkspaceChangingState = ({ actualState, desiredState }) => {
  if (TRANSITIONAL_STATES.includes(actualState)) return true;
  if (STALLED_STATES.includes(actualState)) return STALLED_STATE_ACTIONS.includes(desiredState);
  return actualState !== desiredState;
};

export const getWorkspacesPollInterval = (workspaces, pageVisible) => {
  if (!pageVisible) return null;

  return workspaces.some((workspace) => isWorkspaceChangingState(workspace))
    ? WORKSPACES_LIST_POLL_INTERVAL
    : WORKSPACES_LIST_SETTLED_POLL_INTERVAL;
};

export const isPageVisible = () => !Visibility.hidden();

// Returns a function that stops listening.
export const onPageVisibilityChange = (callback) => {
  const id = Visibility.change(() => callback(isPageVisible()));

  return () => Visibility.unbind(id);
};

export const populateWorkspacesWithProjectDetails = (workspaces, projects) => {
  return workspaces.map((workspace) => {
    const project = projects.find((p) => p.id === workspace.projectId);

    return {
      ...workspace,
      projectName: project?.nameWithNamespace || workspace.projectId,
    };
  });
};

export const fetchProjectsDetails = async (apollo, workspaces) => {
  const projectIds = workspaces.map(({ projectId }) => projectId);

  try {
    const {
      data: { projects },
    } = await apollo.query({
      query: getProjectsDetailsQuery,
      variables: { ids: projectIds },
    });

    return {
      projects: projects.nodes,
    };
  } catch (error) {
    return { error };
  }
};
