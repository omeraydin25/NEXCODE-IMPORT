const modifiedInstances = [];

export function setVueErrorHandler({ instance, handler }) {
  // eslint-disable-next-line no-param-reassign
  instance.$.appContext.config.errorHandler = handler;
  modifiedInstances.push(instance);
}

export function resetVueErrorHandler() {
  modifiedInstances.forEach((instance) => {
    // eslint-disable-next-line no-param-reassign
    instance.$.appContext.config.errorHandler = null;
  });
  modifiedInstances.length = 0;
}
