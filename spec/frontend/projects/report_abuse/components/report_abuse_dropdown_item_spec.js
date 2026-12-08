import { nextTick } from 'vue';
import { GlDisclosureDropdownItem } from '@gitlab/ui';
import { MountingPortal } from 'portal-vue';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import ReportAbuseDropdownItem from '~/projects/report_abuse/components/report_abuse_dropdown_item.vue';
import AbuseCategorySelector from '~/abuse_reports/components/abuse_category_selector.vue';
import { stubComponent } from 'helpers/stub_component';

describe('ReportAbuseDropdownItem', () => {
  let wrapper;

  const ACTION_PATH = '/abuse_reports/add_category';
  const USER_ID = 1;
  const REPORTED_FROM_URL = 'http://example.com';

  const createComponent = (props) => {
    wrapper = shallowMountExtended(ReportAbuseDropdownItem, {
      propsData: {
        ...props,
      },
      provide: {
        reportAbusePath: ACTION_PATH,
        reportedUserId: USER_ID,
        reportedFromUrl: REPORTED_FROM_URL,
      },
      stubs: {
        MountingPortal: stubComponent(MountingPortal, { name: 'MountingPortal' }),
      },
    });
  };

  beforeEach(() => {
    createComponent();
  });

  const findReportAbuseItem = () => wrapper.findComponent(GlDisclosureDropdownItem);
  const findAbuseCategorySelector = () => wrapper.findComponent(AbuseCategorySelector);
  const findMountingPortal = () => wrapper.findComponent(MountingPortal);

  it('renders report abuse dropdown item', () => {
    expect(findReportAbuseItem().props('item')).toEqual({
      text: 'Report abuse',
      extraAttrs: { class: 'dropdown-item' },
    });
  });

  it('renders abuse category selector with the drawer initially closed', () => {
    expect(findAbuseCategorySelector().exists()).toBe(true);

    expect(findAbuseCategorySelector().props('showDrawer')).toBe(false);
  });

  it('renders abuse category selector inside MountingPortal', () => {
    expect(findMountingPortal().attributes()).toMatchObject({
      'mount-to': '#js-report-abuse-drawer',
      name: 'abuse-category-selector',
    });
  });

  describe('when dropdown item action is triggered', () => {
    beforeEach(() => {
      findReportAbuseItem().vm.$emit('action');
      return nextTick();
    });

    it('opens the abuse category selector', () => {
      expect(findAbuseCategorySelector().props('showDrawer')).toBe(true);
    });

    it('closes the abuse category selector', async () => {
      findAbuseCategorySelector().vm.$emit('close-drawer');

      await nextTick();

      expect(findAbuseCategorySelector().props('showDrawer')).toBe(false);
    });
  });
});
