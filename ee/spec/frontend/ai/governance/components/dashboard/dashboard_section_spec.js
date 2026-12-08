import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import DashboardSection from 'ee/ai/governance/components/dashboard/dashboard_section.vue';

describe('DashboardSection', () => {
  let wrapper;

  const createComponent = (props = {}) => {
    wrapper = shallowMountExtended(DashboardSection, {
      propsData: { id: 'ai-governance-agent-activity', title: 'Agent activity', ...props },
      slots: { default: '<div data-testid="section-card">Card</div>' },
    });
  };

  const findSection = () => wrapper.findByTestId('dashboard-section');
  const findHeading = () => wrapper.find('h2');
  const findDescription = () => wrapper.find('p');
  const findGrid = () => findSection().find('div');

  it('renders a section with the id the summary tiles scroll to, named by its heading', () => {
    createComponent();

    expect(findSection().attributes()).toMatchObject({
      id: 'ai-governance-agent-activity',
      'aria-labelledby': 'ai-governance-agent-activity-heading',
    });
    expect(findHeading().attributes('id')).toBe('ai-governance-agent-activity-heading');
    expect(findHeading().text()).toBe('Agent activity');
  });

  it('renders the description when given', () => {
    createComponent({ description: 'Which AI agents are connected?' });

    expect(findDescription().text()).toBe('Which AI agents are connected?');
  });

  it('renders no description by default', () => {
    createComponent();

    expect(findDescription().exists()).toBe(false);
  });

  it('renders its cards in the grid', () => {
    createComponent();

    expect(findGrid().find('[data-testid="section-card"]').text()).toBe('Card');
  });

  it.each`
    columns | present                                                     | absent
    ${1}    | ${[]}                                                       | ${['@md/panel:gl-grid-cols-2', '@lg/panel:gl-grid-cols-3']}
    ${2}    | ${['@md/panel:gl-grid-cols-2']}                             | ${['@lg/panel:gl-grid-cols-3']}
    ${3}    | ${['@md/panel:gl-grid-cols-2', '@lg/panel:gl-grid-cols-3']} | ${[]}
  `('sizes the grid for columns: $columns', ({ columns, present, absent }) => {
    createComponent({ columns });

    const classes = findGrid().classes();

    expect(classes).toEqual(expect.arrayContaining(['gl-grid', 'gl-grid-cols-1', ...present]));
    absent.forEach((className) => expect(classes).not.toContain(className));
  });
});
