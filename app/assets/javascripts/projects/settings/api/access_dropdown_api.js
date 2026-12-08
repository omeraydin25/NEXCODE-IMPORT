import axios from '~/lib/utils/axios_utils';
import {
  autocompleteDeployKeysWithOwnersPath,
  autocompleteUsersPath,
} from '~/lib/utils/path_helpers/autocomplete';

export const getUsers = (query, states) => {
  return axios.get(autocompleteUsersPath({ format: 'json' }), {
    params: {
      search: query,
      per_page: 20,
      active: true,
      project_id: gon.current_project_id,
      push_code: true,
      states,
    },
  });
};

// CE has no project groups autocomplete; the real implementation lives in the EE counterpart.
export const getGroups = () => Promise.resolve({ data: [] });

export const getDeployKeys = (query) => {
  return axios.get(autocompleteDeployKeysWithOwnersPath({ format: 'json' }), {
    params: {
      search: query,
      per_page: 20,
      active: true,
      project_id: gon.current_project_id,
      push_code: true,
    },
  });
};

// CE has no custom roles; the real implementation lives in the EE counterpart.
export const getMemberRoles = () => Promise.resolve({ data: [] });
