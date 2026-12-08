import MockAdapter from 'axios-mock-adapter';
import axios from '~/lib/utils/axios_utils';
import { HTTP_STATUS_OK } from '~/lib/utils/http_status';
import { getUsers, getGroups, getDeployKeys } from '~/projects/settings/api/access_dropdown_api';

describe('access dropdown API', () => {
  let mock;

  beforeEach(() => {
    mock = new MockAdapter(axios);
    window.gon = { current_project_id: 7 };
  });

  afterEach(() => {
    mock.restore();
    delete window.gon;
  });

  describe('getUsers', () => {
    it('fetches users for the current project', async () => {
      const apiResponse = [{ id: 1, username: 'root' }];
      mock.onGet('/-/autocomplete/users.json').replyOnce(HTTP_STATUS_OK, apiResponse);

      const { data } = await getUsers('root', ['active']);

      expect(data).toEqual(apiResponse);
      expect(mock.history.get[0].params).toEqual({
        search: 'root',
        per_page: 20,
        active: true,
        project_id: 7,
        push_code: true,
        states: ['active'],
      });
    });
  });

  describe('getDeployKeys', () => {
    it('fetches deploy keys for the current project', async () => {
      const apiResponse = [{ id: 1, title: 'key' }];
      mock
        .onGet('/-/autocomplete/deploy_keys_with_owners.json')
        .replyOnce(HTTP_STATUS_OK, apiResponse);

      const { data } = await getDeployKeys('key');

      expect(data).toEqual(apiResponse);
      expect(mock.history.get[0].params).toEqual({
        search: 'key',
        per_page: 20,
        active: true,
        project_id: 7,
        push_code: true,
      });
    });
  });

  describe('getGroups', () => {
    it('resolves with no data without making a request', async () => {
      await expect(getGroups()).resolves.toEqual({ data: [] });
      expect(mock.history.get).toHaveLength(0);
    });
  });
});
