import base from 'test_fixtures/graphql/repository/integration/user_workspaces_list.query.graphql.json';
import { defineFixtureVariants } from 'ee_jest/integration/core/fixture_variant_schema';
import { setFixtureData } from 'ee_jest/integration/core/fixture_utils';

const [workspace] = base.data.currentUser.workspaces.nodes;

export default defineFixtureVariants({
  query: 'userWorkspacesList',
  variants: {
    BASE: base,
    STOPPED: setFixtureData(
      base,
      { path: 'currentUser.workspaces.nodes[0]' },
      {
        ...workspace,
        desiredState: 'Stopped',
        actualState: 'Stopped',
      },
    ),
  },
});
