import { shallowMount } from '@vue/test-utils';
import CodeOwnersWrapper from 'ee_component/repository/components/code_owners_wrapper.vue';
import CodeOwners from 'ee/vue_shared/components/code_owners/code_owners.vue';

const BRANCH_RULES_PATH = '/group/project/-/settings/repository#branch-rules';

describe('CodeOwnersWrapper', () => {
  let wrapper;

  const createComponent = ({ provide = {} } = {}) => {
    wrapper = shallowMount(CodeOwnersWrapper, {
      propsData: { projectPath: 'group/project', filePath: 'lib/utils', branch: 'main' },
      provide: {
        codeOwnersAvailable: true,
        canViewBranchRules: true,
        branchRulesPath: BRANCH_RULES_PATH,
        ...provide,
      },
    });
  };

  const findCodeOwners = () => wrapper.findComponent(CodeOwners);

  describe('when code owners is available', () => {
    beforeEach(() => createComponent());

    it('passes the path, branch and branch rules data to CodeOwners', () => {
      expect(findCodeOwners().props()).toEqual({
        projectPath: 'group/project',
        filePath: 'lib/utils',
        branch: 'main',
        canViewBranchRules: true,
        branchRulesPath: BRANCH_RULES_PATH,
      });
    });
  });

  describe('when the user cannot view branch rules', () => {
    beforeEach(() => createComponent({ provide: { canViewBranchRules: false } }));

    it('passes canViewBranchRules as false', () => {
      expect(findCodeOwners().props('canViewBranchRules')).toBe(false);
    });
  });

  describe('when code owners is not available', () => {
    beforeEach(() => createComponent({ provide: { codeOwnersAvailable: false } }));

    it('does not render CodeOwners', () => {
      expect(findCodeOwners().exists()).toBe(false);
    });
  });
});
