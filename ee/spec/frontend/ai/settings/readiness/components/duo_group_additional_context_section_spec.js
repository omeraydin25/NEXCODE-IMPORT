import { GlToggle } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import DuoGroupAdditionalContextSection from 'ee/ai/settings/readiness/components/duo_group_additional_context_section.vue';
import DuoGroupReadinessMcpRow from 'ee/ai/settings/readiness/components/duo_group_readiness_mcp_row.vue';
import DuoReadinessOrbitRow from 'ee/ai/settings/readiness/components/duo_readiness_orbit_row.vue';
import DuoReadinessRow from '~/ai/settings/readiness/components/duo_readiness_row.vue';
import DuoReadinessSection from '~/ai/settings/readiness/components/duo_readiness_section.vue';
import CascadingLockIcon from '~/namespaces/cascading_settings/components/cascading_lock_icon.vue';

const LOCKED_BY_GROUP = {
  lockedByAncestor: true,
  lockedByApplicationSetting: false,
  ancestorNamespace: { fullName: 'my-group', path: '/my-group' },
};

const ROOT_GROUP = {
  onGeneralSettingsPage: false,
  duoWorkflowMcpRootEnabled: false,
  mcpServersAvailable: true,
};

const SUBGROUP = {
  onGeneralSettingsPage: true,
  duoWorkflowMcpRootEnabled: true,
  groupIsRoot: false,
  rootAncestorCascadingSettings: LOCKED_BY_GROUP,
  mcpServersAvailable: true,
};

describe('DuoGroupAdditionalContextSection', () => {
  let wrapper;

  const createComponent = ({ props = {}, provide = ROOT_GROUP } = {}) => {
    wrapper = shallowMountExtended(DuoGroupAdditionalContextSection, {
      propsData: { mcpAvailable: true, mcpEnabled: false, ...props },
      provide,
      stubs: { DuoReadinessRow },
    });
  };

  const findSection = () => wrapper.findComponent(DuoReadinessSection);
  const findOrbitRow = () => wrapper.findComponent(DuoReadinessOrbitRow);
  const findIdeAccessRow = () => wrapper.findComponentByTestId('ide-access-row');
  const findToggle = () => wrapper.findComponent(GlToggle);
  const findLockIcon = () => findIdeAccessRow().findComponent(CascadingLockIcon);

  it('hides the MCP tools row when MCP servers are not available to the viewer', () => {
    createComponent({ provide: { ...ROOT_GROUP, mcpServersAvailable: false } });

    expect(wrapper.findComponent(DuoGroupReadinessMcpRow).exists()).toBe(false);
    expect(findIdeAccessRow().exists()).toBe(true);
  });

  it('renders the MCP tools heading over its two nested rows', () => {
    createComponent();

    expect(findSection().props()).toMatchObject({
      title: 'Additional context',
      subtitle: 'Features that give agents more context to work with.',
      headingTag: 'h2',
    });
    expect(wrapper.findAllComponents(DuoReadinessRow).at(0).props()).toMatchObject({
      title: 'MCP tools',
      description: 'Agents can use MCP tools to connect to external data and services.',
      status: null,
      nested: false,
    });
    expect(wrapper.findComponent(DuoGroupReadinessMcpRow).props('nested')).toBe(true);
    expect(findIdeAccessRow().props('nested')).toBe(true);
  });

  describe('GitLab Orbit row', () => {
    const duoOrbit = {
      enabled: false,
      canEnable: true,
      rootGroupPath: 'my-group',
      graphPath: '/-/dashboard/orbit',
    };

    it('renders first, as a group row, when Orbit is available', () => {
      createComponent({ provide: { ...ROOT_GROUP, groupFullPath: 'my-group', duoOrbit } });

      expect(findOrbitRow().props()).toMatchObject({
        group: true,
        orbit: duoOrbit,
        fullPath: 'my-group',
      });
      expect(findSection().element.firstElementChild).toBe(findOrbitRow().element);
    });

    it('is hidden when Orbit is not available', () => {
      createComponent();

      expect(findOrbitRow().exists()).toBe(false);
    });
  });

  it('uses a lower heading level inside the General settings page', () => {
    createComponent({ provide: { ...ROOT_GROUP, onGeneralSettingsPage: true } });

    expect(findSection().props('headingTag')).toBe('h4');
  });

  describe('IDE access on a top-level group that controls it', () => {
    it('is to-do with the toggle off', () => {
      createComponent();

      expect(findIdeAccessRow().props()).toMatchObject({
        status: 'todo',
        description: 'Allow the IDE to access external MCP tools.',
      });
      expect(findToggle().props()).toMatchObject({ value: false, disabled: false });
      expect(findLockIcon().exists()).toBe(false);
    });

    it('is done with the toggle on', () => {
      createComponent({ props: { mcpEnabled: true } });

      expect(findIdeAccessRow().props('status')).toBe('done');
      expect(findToggle().props('value')).toBe(true);
    });

    it('reports toggle changes to the form', () => {
      createComponent();

      findToggle().vm.$emit('change', true);

      expect(wrapper.emitted('mcp-change')).toEqual([[true]]);
    });
  });

  describe('IDE access on a subgroup', () => {
    it("shows the top-level group's value, locked", () => {
      createComponent({ props: { mcpAvailable: false }, provide: SUBGROUP });

      expect(findIdeAccessRow().props('status')).toBe('done');
      expect(findToggle().props()).toMatchObject({ value: true, disabled: true });
      expect(findLockIcon().props()).toMatchObject({
        isLockedByGroupAncestor: true,
        ancestorNamespace: LOCKED_BY_GROUP.ancestorNamespace,
      });
    });
  });

  describe('while GitLab Duo or the Agent Platform is off', () => {
    beforeEach(() => {
      createComponent({
        props: { mcpEnabled: true, foundationOn: false },
        provide: {
          ...ROOT_GROUP,
          groupFullPath: 'my-group',
          duoOrbit: { enabled: true, canEnable: true, rootGroupPath: 'my-group' },
        },
      });
    });

    it('keeps IDE access to-do while its toggle is on', () => {
      expect(findIdeAccessRow().props('status')).toBe('todo');
      expect(findToggle().props('value')).toBe(true);
    });

    it('tells the Orbit and MCP tools rows', () => {
      expect(findOrbitRow().props('foundationOn')).toBe(false);
      expect(wrapper.findComponent(DuoGroupReadinessMcpRow).props('foundationOn')).toBe(false);
    });
  });

  it('offers no control on a top-level group that cannot set IDE access', () => {
    createComponent({ props: { mcpAvailable: false } });

    expect(findToggle().exists()).toBe(false);
    expect(findLockIcon().exists()).toBe(false);
  });
});
