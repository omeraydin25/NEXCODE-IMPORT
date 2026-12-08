import {
  parseReadinessUrlState,
  buildReadinessUrl,
  writeReadinessUrl,
  clearReadinessUrl,
} from 'ee/work_items/components/implementation_widget/use_readiness_drawer_state';
import * as urlUtility from '~/lib/utils/url_utility';

describe('readiness drawer URL state', () => {
  let originalLocation;
  let updateHistorySpy;

  const setLocation = (search) => {
    Object.defineProperty(window, 'location', {
      configurable: true,
      value: {
        ...window.location,
        search,
        href: `http://test.host/group/project/-/work_items/1${search}`,
      },
    });
  };

  beforeEach(() => {
    originalLocation = window.location;
    updateHistorySpy = jest.spyOn(urlUtility, 'updateHistory').mockImplementation(() => {});
  });

  afterEach(() => {
    Object.defineProperty(window, 'location', {
      configurable: true,
      value: originalLocation,
    });
  });

  describe('parseReadinessUrlState', () => {
    it.each(['', '?show=workplan', '?show=decision-log', '?show=eyJpaWQiOiI0NiJ9'])(
      'returns false for "%s"',
      (search) => {
        expect(parseReadinessUrlState(search)).toBe(false);
      },
    );

    it('returns true for ?show=readiness', () => {
      expect(parseReadinessUrlState('?show=readiness')).toBe(true);
    });

    it('reads the current location by default', () => {
      setLocation('?show=readiness');

      expect(parseReadinessUrlState()).toBe(true);
    });
  });

  describe('buildReadinessUrl', () => {
    it('adds show=readiness', () => {
      setLocation('');

      expect(buildReadinessUrl()).toMatch(/show=readiness/);
    });

    it('replaces another panel and drops the stale workplan state', () => {
      setLocation('?show=workplan&workplan_state=edit');

      const url = buildReadinessUrl();

      expect(url).toMatch(/show=readiness/);
      expect(url).not.toMatch(/show=workplan/);
      expect(url).not.toMatch(/workplan_state/);
    });
  });

  describe('writeReadinessUrl', () => {
    it('writes show=readiness once', () => {
      setLocation('');
      writeReadinessUrl();

      expect(updateHistorySpy).toHaveBeenCalledTimes(1);
      expect(updateHistorySpy.mock.calls[0][0].url).toMatch(/show=readiness/);
    });

    it('does not push a duplicate history entry', () => {
      setLocation('?show=readiness');
      writeReadinessUrl();

      expect(updateHistorySpy).not.toHaveBeenCalled();
    });
  });

  describe('clearReadinessUrl', () => {
    it('strips its own param', () => {
      setLocation('?show=readiness');
      clearReadinessUrl();

      expect(updateHistorySpy).toHaveBeenCalledTimes(1);
      expect(updateHistorySpy.mock.calls[0][0].url).not.toMatch(/show=/);
    });

    it.each(['?show=workplan', '?show=decision-log', '?show=eyJpaWQiOiI0NiJ9', ''])(
      'leaves "%s" untouched',
      (search) => {
        setLocation(search);
        clearReadinessUrl();

        expect(updateHistorySpy).not.toHaveBeenCalled();
      },
    );
  });
});
