import { GlIcon } from '@gitlab/ui';
import { mountExtended } from 'helpers/vue_test_utils_helper';
import RolePermissionComparison from 'ee/packages_and_registries/artifact_registry/repositories/detail/access/role_permission_comparison.vue';

describe('ArtifactRegistryRolePermissionComparison', () => {
  let wrapper;

  const createComponent = (props) => {
    wrapper = mountExtended(RolePermissionComparison, {
      propsData: { directRole: 'ARTIFACT_MANAGER', inheritedRole: 'ARTIFACT_VIEWER', ...props },
    });
  };

  const findHeaders = () => wrapper.findAll('th').wrappers.map((th) => th.text());
  const findRows = () => wrapper.findAll('tbody tr').wrappers;
  const allowedIn = (column) =>
    findRows()
      .filter((row) => row.find(`[data-testid="${column}"]`).findComponent(GlIcon).exists())
      .map((row) => row.find('td').text());

  it('names the permissions, the direct role, and the inherited role in its header', () => {
    createComponent();

    expect(findHeaders()).toEqual([
      'Permissions',
      'Direct: Artifact Manager',
      'Organization access: Artifact Viewer',
    ]);
  });

  it('lists every permission in order', () => {
    createComponent();

    expect(findRows().map((row) => row.find('td').text())).toEqual([
      'Read artifact',
      'Create artifact',
      'Delete artifact',
      'Read repository',
      'Update repository',
      'Delete repository',
      'Manage repository access',
      'Create repository upstream',
      'Update repository upstream',
      'Delete repository upstream',
    ]);
  });

  it.each`
    role                      | permissions
    ${'ARTIFACT_VIEWER'}      | ${['Read artifact', 'Read repository']}
    ${'ARTIFACT_CONTRIBUTOR'} | ${['Read artifact', 'Create artifact', 'Read repository']}
    ${'ARTIFACT_MANAGER'}     | ${['Read artifact', 'Create artifact', 'Delete artifact', 'Read repository', 'Update repository', 'Create repository upstream', 'Update repository upstream', 'Delete repository upstream']}
  `('checks the permissions $role holds', ({ role, permissions }) => {
    createComponent({ directRole: role, inheritedRole: role });

    expect(allowedIn('direct')).toEqual(permissions);
    expect(allowedIn('inherited')).toEqual(permissions);
  });

  it('checks every permission for Artifact Admin', () => {
    createComponent({ directRole: 'ARTIFACT_ADMIN' });

    expect(allowedIn('direct')).toHaveLength(10);
    expect(allowedIn('inherited')).toEqual(['Read artifact', 'Read repository']);
  });

  it('says for screen readers whether each role holds a permission', () => {
    createComponent();

    const [, createArtifact] = findRows();

    expect(createArtifact.find('[data-testid="direct"]').text()).toBe('Allowed');
    expect(createArtifact.find('[data-testid="inherited"]').text()).toBe('Not allowed');
  });
});
