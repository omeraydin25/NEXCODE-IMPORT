import { setHTMLFixture, resetHTMLFixture } from 'helpers/fixtures';
import { initSpotlightHover } from '~/super_sidebar/spotlight_hover';

describe('initSpotlightHover', () => {
  let container;
  let item;
  let label;
  let other;
  let destroy;
  let motionQuery;

  const dispatchPointerMove = (target, { clientX, clientY, pointerType }) => {
    // jsdom has no PointerEvent constructor, so pointerType is added by hand.
    const event = new MouseEvent('pointermove', { bubbles: true, clientX, clientY });
    Object.defineProperty(event, 'pointerType', { value: pointerType });
    target.dispatchEvent(event);
  };

  const move = (target, clientX, clientY) =>
    dispatchPointerMove(target, { clientX, clientY, pointerType: 'mouse' });

  const nextFrame = () => jest.advanceTimersByTime(16);

  const position = (el) => [
    el.style.getPropertyValue('--super-sidebar-spotlight-x'),
    el.style.getPropertyValue('--super-sidebar-spotlight-y'),
  ];

  const isResting = (el = item) => el.classList.contains('super-sidebar-spotlight-resting');

  beforeEach(() => {
    // Modern timers also fake Date.now, which the rest delay is measured with.
    jest.useFakeTimers({ legacyFakeTimers: false });
    setHTMLFixture(`
      <div data-testid="container">
        <a class="gl-nav-item" data-testid="item"><span data-testid="label">A</span></a>
        <a class="gl-nav-item" data-testid="other">B</a>
        <span data-testid="gap"></span>
      </div>
    `);
    container = document.querySelector('[data-testid="container"]');
    item = document.querySelector('[data-testid="item"]');
    label = document.querySelector('[data-testid="label"]');
    other = document.querySelector('[data-testid="other"]');
    jest.spyOn(item, 'getBoundingClientRect').mockReturnValue({ left: 10, top: 100 });
    // jsdom never reports :hover.
    jest.spyOn(item, 'matches').mockImplementation((selector) => selector === ':hover');
    motionQuery = { matches: true };
    jest.spyOn(window, 'matchMedia').mockReturnValue(motionQuery);

    destroy = initSpotlightHover(container);
  });

  afterEach(() => {
    destroy?.();
    destroy = null;
    resetHTMLFixture();
  });

  it('writes the cursor position relative to the hovered item once per frame', () => {
    move(label, 20, 110);
    move(label, 30, 112);
    expect(position(item)).toEqual(['', '']);

    nextFrame();

    expect(item.getBoundingClientRect).toHaveBeenCalledTimes(1);
    expect(position(item)).toEqual(['20px', '12px']);
  });

  it('ignores pointers that are not a mouse', () => {
    dispatchPointerMove(label, { clientX: 20, clientY: 110, pointerType: 'touch' });
    nextFrame();

    expect(position(item)).toEqual(['', '']);
  });

  it('ignores movement outside nav items', () => {
    move(document.querySelector('[data-testid="gap"]'), 20, 110);
    nextFrame();

    expect(position(item)).toEqual(['', '']);
  });

  it('does nothing when the user prefers reduced motion', () => {
    expect(window.matchMedia).toHaveBeenCalledWith('(prefers-reduced-motion: no-preference)');

    motionQuery.matches = false;
    move(label, 20, 110);
    jest.advanceTimersByTime(500);

    expect(position(item)).toEqual(['', '']);
    expect(isResting()).toBe(false);
  });

  describe('resting', () => {
    beforeEach(() => {
      move(label, 20, 110);
    });

    it('marks the hovered item as resting after 500ms without movement', () => {
      jest.advanceTimersByTime(499);
      expect(isResting()).toBe(false);

      jest.advanceTimersByTime(1);
      expect(isResting()).toBe(true);
    });

    it('waits for 500ms after the last move, not the first', () => {
      jest.advanceTimersByTime(400);
      move(label, 21, 110);
      jest.advanceTimersByTime(400);
      expect(isResting()).toBe(false);

      jest.advanceTimersByTime(100);
      expect(isResting()).toBe(true);
    });

    it('wakes the item on the next move', () => {
      jest.advanceTimersByTime(500);
      move(label, 21, 110);

      expect(isResting()).toBe(false);
    });

    it('wakes the item when the cursor moves to another item', () => {
      jest.advanceTimersByTime(500);
      move(other, 21, 140);

      expect(isResting()).toBe(false);
    });

    it('wakes the item when the cursor moves off nav items', () => {
      jest.advanceTimersByTime(500);
      move(document.querySelector('[data-testid="gap"]'), 21, 160);

      expect(isResting()).toBe(false);
    });

    it('rests the item the cursor moved to, not the one it left', () => {
      jest.spyOn(other, 'matches').mockImplementation((selector) => selector === ':hover');
      item.matches.mockReturnValue(false);
      jest.advanceTimersByTime(400);
      move(other, 21, 140);
      jest.advanceTimersByTime(500);

      expect(isResting(other)).toBe(true);
      expect(isResting(item)).toBe(false);
    });

    it('wakes the item when the cursor leaves the container', () => {
      jest.advanceTimersByTime(500);
      container.dispatchEvent(new MouseEvent('pointerleave'));

      expect(isResting()).toBe(false);
    });

    it('does not mark an item the cursor has left', () => {
      item.matches.mockReturnValue(false);
      jest.advanceTimersByTime(500);

      expect(isResting()).toBe(false);
    });
  });

  it('cancels a pending frame when destroyed', () => {
    move(label, 20, 110);
    destroy();
    nextFrame();

    expect(position(item)).toEqual(['', '']);
  });

  it('cancels a pending rest when destroyed', () => {
    move(label, 20, 110);
    destroy();
    jest.advanceTimersByTime(500);

    expect(isResting()).toBe(false);
  });

  describe('when destroyed', () => {
    beforeEach(() => {
      move(label, 20, 110);
      jest.advanceTimersByTime(500);
      destroy();
    });

    it('removes the resting class', () => {
      expect(isResting()).toBe(false);
    });

    it('stops listening', () => {
      move(label, 40, 115);
      jest.advanceTimersByTime(500);

      expect(isResting()).toBe(false);
    });
  });
});
