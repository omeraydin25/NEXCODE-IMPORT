import base from 'test_fixtures/graphql/organizations/access/integration/get_resource_members.query.graphql.json';
import cannotManage from 'test_fixtures/graphql/organizations/access/integration/get_resource_members_cannot_manage.query.graphql.json';
import { defineFixtureVariants } from 'ee_jest/integration/core/fixture_variant_schema';

export default defineFixtureVariants({
  query: 'getOrganizationAccessResourceMembers',
  variants: {
    BASE: base,
    CANNOT_MANAGE: cannotManage,
  },
});
