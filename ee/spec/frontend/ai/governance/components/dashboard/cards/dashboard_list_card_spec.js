import { GlAlert, GlCard, GlDashboardPanel, GlLoadingIcon } from '@gitlab/ui';
import { mountExtended } from 'helpers/vue_test_utils_helper';
import { RENDER_ALL_SLOTS_TEMPLATE, stubComponent } from 'helpers/stub_component';
import { useMockInternalEventsTracking } from 'helpers/tracking_internal_events_helper';
import DashboardListCard from 'ee/ai/governance/components/dashboard/cards/dashboard_list_card.vue';

const CARD_LINK_EVENT = 'click_card_link_on_ai_governance_dashboard';

describe('DashboardListCard', () => {
  let wrapper;

  const { bindInternalEventDocument } = useMockInternalEventsTracking();

  const createComponent = (props = {}, { provide = {}, slots = {}, stubs = {} } = {}) => {
    wrapper = mountExtended(DashboardListCard, {
      propsData: {
        title: 'Most recent sessions',
        viewAllText: 'View all audit logs',
        viewAllHref: '?tab=agent-artifacts',
        ...props,
      },
      provide,
      slots: {
        default: '<li data-testid="row">A row</li>',
        ...slots,
      },
      stubs,
    });
  };

  const findViewAllLink = () => wrapper.findByTestId('view-all-link');
  const findPanel = () => wrapper.findComponent(GlDashboardPanel);
  const findRow = () => wrapper.findByTestId('row');
  const findEmptyState = () => wrapper.findByTestId('empty-state');

  it('renders the title, the rows and the view-all link', () => {
    createComponent();

    expect(findPanel().exists()).toBe(false);
    expect(wrapper.find('h2').text()).toBe('Most recent sessions');
    expect(wrapper.findByTestId('row').exists()).toBe(true);
    expect(findViewAllLink().attributes('aria-label')).toBe('View all audit logs');
    expect(findViewAllLink().text()).toBe('View all');
    expect(findViewAllLink().attributes('href')).toBe('?tab=agent-artifacts');
  });

  it('ignores the table slot and the view-all label outside the GA layout', () => {
    createComponent(
      { viewAllLabel: 'View in audit log' },
      { slots: { table: '<div data-testid="table">A table</div>' } },
    );

    expect(wrapper.findByTestId('table').exists()).toBe(false);
    expect(findRow().exists()).toBe(true);
    expect(findViewAllLink().text()).toBe('View all');
  });

  it('renders no view-all link without an href', () => {
    createComponent({ viewAllHref: null });

    expect(findViewAllLink().exists()).toBe(false);
  });

  describe('when empty', () => {
    it('renders the empty text in place of the rows', () => {
      createComponent({ isEmpty: true, emptyText: 'No sessions yet.' });

      expect(findEmptyState().text()).toBe('No sessions yet.');
      expect(findRow().exists()).toBe(false);
    });

    it('renders the empty slot in place of the empty text', () => {
      createComponent(
        { isEmpty: true, emptyText: 'No sessions yet.' },
        { slots: { empty: '<p data-testid="custom-empty">Turn sessions on.</p>' } },
      );

      expect(findEmptyState().text()).toBe('Turn sessions on.');
      expect(wrapper.findByTestId('custom-empty').exists()).toBe(true);
    });
  });

  describe('with a tracking label', () => {
    beforeEach(() => {
      createComponent({ trackingLabel: 'audit_trail' });
    });

    it('marks the view-all link as a card link click for that card', () => {
      expect(findViewAllLink().attributes()).toMatchObject({
        'data-event-tracking': CARD_LINK_EVENT,
        'data-event-label': 'audit_trail',
        'data-event-property': 'view_all',
      });
    });

    it('tracks a click on the view-all link with the card label', () => {
      const { triggerEvent, trackEventSpy } = bindInternalEventDocument(wrapper.element);

      triggerEvent('[data-testid="view-all-link"]');

      expect(trackEventSpy).toHaveBeenCalledWith(CARD_LINK_EVENT, {
        label: 'audit_trail',
        property: 'view_all',
      });
    });
  });

  describe('without a tracking label', () => {
    beforeEach(() => {
      createComponent();
    });

    it('leaves the view-all link untracked', () => {
      const attributes = findViewAllLink().attributes();

      expect(attributes).not.toHaveProperty('data-event-tracking');
      expect(attributes).not.toHaveProperty('data-event-label');
      expect(attributes).not.toHaveProperty('data-event-property');
    });

    it('does not track a click on the view-all link', () => {
      const { triggerEvent, trackEventSpy } = bindInternalEventDocument(wrapper.element);

      triggerEvent('[data-testid="view-all-link"]');

      expect(trackEventSpy).not.toHaveBeenCalled();
    });
  });

  describe('with the GA layout', () => {
    const createGaComponent = (props = {}, options = {}) =>
      createComponent(props, {
        provide: { aiGovernanceGaLayout: true },
        stubs: {
          GlDashboardPanel: stubComponent(GlDashboardPanel, {
            template: RENDER_ALL_SLOTS_TEMPLATE,
          }),
        },
        ...options,
      });

    const findSlot = (name) => wrapper.findByTestId(`slot-${name}`);

    it('renders a dashboard panel with the title as an h3 instead of a card', () => {
      createGaComponent();

      expect(findPanel().attributes('data-testid')).toBe('dashboard-list-panel');
      expect(findPanel().props()).toMatchObject({ title: 'Most recent sessions', titleTag: 'h3' });
      expect(wrapper.findComponent(GlCard).exists()).toBe(false);
      expect(findSlot('body').find('[data-testid="row"]').exists()).toBe(true);
    });

    it('passes the subtitle to the panel', () => {
      createGaComponent({ subtitle: 'Last 30 days' });

      expect(findPanel().props('subtitle')).toBe('Last 30 days');
    });

    it('puts the title badge in the panel filters', () => {
      createGaComponent({}, { slots: { 'title-badge': '<span data-testid="badge">Beta</span>' } });

      expect(findSlot('filters').find('[data-testid="badge"]').exists()).toBe(true);
    });

    it('puts the tracked view-all link in the footer and leaves out the footnote', () => {
      createGaComponent({ footnote: 'Shows the last 180 days.', trackingLabel: 'audit_trail' });

      expect(wrapper.findByTestId('card-footnote').exists()).toBe(false);
      expect(findSlot('footer').find('[data-testid="view-all-link"]').attributes()).toMatchObject({
        href: '?tab=agent-artifacts',
        'aria-label': 'View all audit logs',
        'data-event-tracking': CARD_LINK_EVENT,
        'data-event-label': 'audit_trail',
        'data-event-property': 'view_all',
      });
    });

    it('renders no filters or footer when there is nothing to show', () => {
      createGaComponent({ viewAllHref: null });

      expect(findSlot('filters').exists()).toBe(false);
      expect(findSlot('footer').exists()).toBe(false);
    });

    describe('with a table', () => {
      const table = '<div data-testid="table">A table</div>';

      it('renders the table slot in the panel body in place of the rows', () => {
        createGaComponent({}, { slots: { table } });

        expect(findSlot('body').find('[data-testid="table"]').exists()).toBe(true);
        expect(findRow().exists()).toBe(false);
        expect(findSlot('body').find('ul').exists()).toBe(false);
      });

      it('leaves the line above the footer link to the table', () => {
        createGaComponent({}, { slots: { table } });

        expect(findViewAllLink().element.parentElement.classList).not.toContain('gl-border-t');
      });

      it.each`
        state        | props
        ${'loading'} | ${{ loading: true }}
        ${'error'}   | ${{ errorText: 'Failed' }}
        ${'empty'}   | ${{ isEmpty: true, emptyText: 'None' }}
      `('shows the $state state instead of the table', ({ props }) => {
        createGaComponent(props, { slots: { table } });

        expect(wrapper.findByTestId('table').exists()).toBe(false);
      });

      it.each`
        state        | props
        ${'loading'} | ${{ loading: true }}
        ${'error'}   | ${{ errorText: 'Failed' }}
        ${'empty'}   | ${{ isEmpty: true, emptyText: 'None' }}
      `('keeps the line above the footer link in the $state state', ({ props }) => {
        createGaComponent(props, { slots: { table } });

        expect(findViewAllLink().element.parentElement.classList).toContain('gl-border-t');
      });
    });

    it('keeps the line above the footer link for list rows', () => {
      createGaComponent();

      expect(findViewAllLink().element.parentElement.classList).toContain('gl-border-t');
    });

    it('shows the view-all label as the footer link text and name', () => {
      createGaComponent({ viewAllLabel: 'View in audit log' });

      expect(findViewAllLink().text()).toBe('View in audit log');
      expect(findViewAllLink().attributes('aria-label')).toBeUndefined();
    });

    it.each`
      state        | props                                   | find
      ${'loading'} | ${{ loading: true }}                    | ${() => wrapper.findComponent(GlLoadingIcon)}
      ${'error'}   | ${{ errorText: 'Failed' }}              | ${() => wrapper.findComponent(GlAlert)}
      ${'empty'}   | ${{ isEmpty: true, emptyText: 'None' }} | ${() => wrapper.findByTestId('empty-state')}
    `('shows the $state state instead of the rows', ({ props, find }) => {
      createGaComponent(props);

      expect(find().exists()).toBe(true);
      expect(findRow().exists()).toBe(false);
    });

    it('renders the empty slot in the panel body in place of the empty text', () => {
      createGaComponent(
        { isEmpty: true, emptyText: 'No sessions yet.' },
        { slots: { empty: '<p data-testid="custom-empty">Turn sessions on.</p>' } },
      );

      expect(findSlot('body').find('[data-testid="empty-state"]').text()).toBe('Turn sessions on.');
      expect(findSlot('body').find('[data-testid="custom-empty"]').exists()).toBe(true);
      expect(findRow().exists()).toBe(false);
    });
  });
});
