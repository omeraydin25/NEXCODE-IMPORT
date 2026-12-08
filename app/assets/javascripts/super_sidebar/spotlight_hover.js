const RESTING_CLASS = 'super-sidebar-spotlight-resting';
const REST_DELAY_MS = 500;

const ITEM_SELECTOR = '.gl-nav-item';
const MOTION_ALLOWED_QUERY = '(prefers-reduced-motion: no-preference)';

export const initSpotlightHover = (container) => {
  // Live list, so `.matches` follows OS setting changes. Mirrors the CSS gate.
  const motionAllowed = window.matchMedia(MOTION_ALLOWED_QUERY);
  let item = null;
  let pointerX = 0;
  let pointerY = 0;
  let frame = null;
  let lastMoveAt = 0;
  let restTimer = null;
  let restingItem = null;

  const paint = () => {
    frame = null;
    if (!item?.isConnected) return;

    const { left, top } = item.getBoundingClientRect();
    item.style.setProperty('--super-sidebar-spotlight-x', `${pointerX - left}px`);
    item.style.setProperty('--super-sidebar-spotlight-y', `${pointerY - top}px`);
  };

  const wake = () => {
    restingItem?.classList.remove(RESTING_CLASS);
    restingItem = null;
  };

  // One timer per rest period rather than one per pointermove: it reschedules
  // itself for the remaining time until the cursor has been still long enough.
  const checkRest = () => {
    const idleFor = Date.now() - lastMoveAt;
    if (idleFor < REST_DELAY_MS) {
      restTimer = setTimeout(checkRest, REST_DELAY_MS - idleFor);
      return;
    }

    restTimer = null;
    if (item?.isConnected && item.matches(':hover')) {
      restingItem = item;
      item.classList.add(RESTING_CLASS);
    }
  };

  const onPointerMove = (event) => {
    if (event.pointerType !== 'mouse' || !motionAllowed.matches) return;

    wake();
    item = event.target.closest(ITEM_SELECTOR);
    if (!item) return;

    pointerX = event.clientX;
    pointerY = event.clientY;
    frame ??= requestAnimationFrame(paint);

    lastMoveAt = Date.now();
    restTimer ??= setTimeout(checkRest, REST_DELAY_MS);
  };

  const onPointerLeave = () => {
    wake();
    item = null;
  };

  container.addEventListener('pointermove', onPointerMove, { passive: true });
  container.addEventListener('pointerleave', onPointerLeave, { passive: true });

  return () => {
    container.removeEventListener('pointermove', onPointerMove);
    container.removeEventListener('pointerleave', onPointerLeave);
    cancelAnimationFrame(frame);
    clearTimeout(restTimer);
    wake();
  };
};
