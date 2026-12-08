import axios from '~/lib/utils/axios_utils';
import { buildApiUrl } from '~/api/api_utils';
import { autocompleteProjectGroupsPath } from 'ee/lib/utils/path_helpers/autocomplete';

export { getUsers, getDeployKeys } from '~/projects/settings/api/access_dropdown_api';

export const getGroups = ({
  withProjectAccess = false,
  projectId = gon.current_project_id,
  search,
} = {}) => {
  return axios.get(autocompleteProjectGroupsPath({ format: 'json' }), {
    params: {
      project_id: projectId,
      with_project_access: withProjectAccess,
      search,
    },
  });
};

const MEMBER_ROLES_PATH = '/api/:version/groups/:id/member_roles';

export const getMemberRoles = (namespaceId) => {
  if (!namespaceId) {
    return Promise.reject(new Error('namespaceId is required'));
  }
  return axios.get(buildApiUrl(MEMBER_ROLES_PATH).replace(':id', encodeURIComponent(namespaceId)));
};
