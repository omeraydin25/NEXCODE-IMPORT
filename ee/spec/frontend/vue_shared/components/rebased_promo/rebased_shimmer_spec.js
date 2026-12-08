import { shallowMount } from '@vue/test-utils';
import { useMockIntersectionObserver, useMockResizeObserver } from 'helpers/mock_dom_observer';
import RebasedShimmer from 'ee/vue_shared/components/rebased_promo/rebased_shimmer.vue';

// Top-left corners of the dots the wave field lights on a 12x12 canvas at the starting phase.
const FIRST_FRAME_DOTS = [
  [0, 0],
  [3, 0],
  [6, 0],
  [3, 3],
  [9, 3],
  [0, 6],
  [3, 6],
  [6, 6],
  [9, 6],
  [3, 9],
  [9, 9],
];

describe('RebasedShimmer', () => {
  let wrapper;
  let getContextSpy;
  let colorScheme;
  let tick;
  const { trigger: triggerIntersection } = useMockIntersectionObserver();
  const { trigger: triggerResize } = useMockResizeObserver();

  const createComponent = ({ reducedMotion = false } = {}) => {
    colorScheme = { addEventListener: jest.fn(), removeEventListener: jest.fn() };
    jest.spyOn(window, 'matchMedia').mockImplementation((query) => ({
      ...colorScheme,
      matches: reducedMotion && query.includes('reduced-motion'),
    }));
    wrapper = shallowMount(RebasedShimmer);
  };

  const fill = () => getContextSpy.mock.results[0].value.fill;
  const rect = () => getContextSpy.mock.results[0].value.rect;
  const drawnDots = () => rect().mock.calls.map(([x, y]) => [x, y]);
  const observer = () => global.IntersectionObserver.mock.results[0].value;
  const resizeObserver = () => global.ResizeObserver.mock.results[0].value;

  beforeEach(() => {
    getContextSpy = jest.spyOn(HTMLCanvasElement.prototype, 'getContext');
    // jsdom has no layout, so give the canvas a size or the dot grid is empty.
    jest.spyOn(Element.prototype, 'clientWidth', 'get').mockReturnValue(12);
    jest.spyOn(Element.prototype, 'clientHeight', 'get').mockReturnValue(12);
    jest.spyOn(window, 'requestAnimationFrame').mockImplementation((callback) => {
      tick = callback;
      return 1;
    });
    jest.spyOn(window, 'cancelAnimationFrame');
  });

  it('hides the canvas from assistive technology', () => {
    createComponent();

    expect(wrapper.attributes('aria-hidden')).toBe('true');
  });

  it('draws the first frame of the wave on mount', () => {
    createComponent();

    expect(drawnDots()).toEqual(FIRST_FRAME_DOTS);
    expect(rect()).toHaveBeenCalledWith(0, 0, 2, 2);
  });

  it('advances the wave on each animation tick', () => {
    createComponent();
    rect().mockClear();

    tick(1000);

    expect(drawnDots()).not.toHaveLength(0);
    expect(drawnDots()).not.toEqual(FIRST_FRAME_DOTS);
  });

  it('resizes the canvas to fill the card and redraws', () => {
    createComponent();
    jest.spyOn(wrapper.element, 'clientWidth', 'get').mockReturnValue(900);
    jest.spyOn(wrapper.element, 'clientHeight', 'get').mockReturnValue(150);
    rect().mockClear();

    triggerResize(wrapper.element);

    expect(wrapper.element.width).toBe(900);
    expect(wrapper.element.height).toBe(150);
    expect(Math.max(...drawnDots().map(([x]) => x))).toBeGreaterThan(850);
    expect(Math.max(...drawnDots().map(([, y]) => y))).toBeGreaterThan(140);
  });

  it('stops drawing while the canvas is offscreen', () => {
    createComponent();
    triggerIntersection(wrapper.element, { entry: { isIntersecting: false } });
    rect().mockClear();

    tick(1000);

    expect(rect()).not.toHaveBeenCalled();
  });

  it('settles on a still frame after one wave cycle', () => {
    createComponent();
    const disconnectSpy = jest.spyOn(observer(), 'disconnect');
    // Each tick advances at most 100ms, so one 12.5s cycle takes 125 ticks.
    const runTicks = (from, count) => {
      for (let i = from; i < from + count; i += 1) tick(i * 100);
    };

    runTicks(1, 100);

    expect(window.cancelAnimationFrame).not.toHaveBeenCalled();

    runTicks(101, 50);

    expect(window.cancelAnimationFrame).toHaveBeenCalledWith(1);
    expect(disconnectSpy).toHaveBeenCalled();
  });

  describe('when the colour scheme changes', () => {
    afterEach(() => {
      document.documentElement.classList.remove('gl-dark');
    });

    it('redraws in the new ink colour', () => {
      createComponent();
      const [[, onChange]] = colorScheme.addEventListener.mock.calls;
      const ctx = getContextSpy.mock.results[0].value;
      const calls = fill().mock.calls.length;
      const lightFillStyle = ctx.fillStyle;

      document.documentElement.classList.add('gl-dark');
      onChange();

      expect(fill().mock.calls.length).toBeGreaterThan(calls);
      expect(ctx.fillStyle).not.toBe(lightFillStyle);
      expect(ctx.fillStyle).toMatch(/247,\s*247,\s*245/);
    });
  });

  it('cleans up when destroyed', () => {
    createComponent();
    const disconnectSpy = jest.spyOn(observer(), 'disconnect');
    const resizeDisconnectSpy = jest.spyOn(resizeObserver(), 'disconnect');

    wrapper.destroy();

    expect(window.cancelAnimationFrame).toHaveBeenCalledWith(1);
    expect(disconnectSpy).toHaveBeenCalled();
    expect(resizeDisconnectSpy).toHaveBeenCalled();
    expect(colorScheme.removeEventListener).toHaveBeenCalledWith('change', expect.any(Function));
  });

  describe('when the user prefers reduced motion', () => {
    it('draws a still frame without animating', () => {
      createComponent({ reducedMotion: true });

      expect(drawnDots()).toEqual(FIRST_FRAME_DOTS);
      expect(window.requestAnimationFrame).not.toHaveBeenCalled();
    });
  });
});
