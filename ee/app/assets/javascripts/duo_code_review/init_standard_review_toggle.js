export const initStandardReviewToggle = () => {
  const allowedCheckbox = document.querySelector('.js-duo-code-review-standard-allowed');
  const liteOption = document.querySelector('.js-duo-code-review-lite-level');
  const standardOption = document.querySelector('.js-duo-code-review-standard-level');

  if (!allowedCheckbox || !liteOption || !standardOption) {
    return;
  }

  // Disabled radios are not submitted, so saving keeps the stored level instead of
  // overwriting it. The server resets Standard to Lite when Standard reviews are turned off.
  const update = () => {
    const disabled = !allowedCheckbox.checked;

    liteOption.disabled = disabled;
    standardOption.disabled = disabled;
  };

  update();
  allowedCheckbox.addEventListener('change', update);
};
