export const pickHTMLAttributes = (element, names, { ignoredValues = {} } = {}) =>
  Object.fromEntries(
    names
      .filter((name) => element.hasAttribute(name))
      .map((name) => [name, element.getAttribute(name)])
      .filter(([name, value]) => ignoredValues[name] !== value),
  );

export const htmlAttributes = (names, options) => ({
  htmlAttributes: {
    default: {},
    parseHTML: (element) => pickHTMLAttributes(element, names, options),
    renderHTML: (attrs) => attrs.htmlAttributes,
  },
});

export const hasHTMLAttributes = (attrs) => Object.keys(attrs.htmlAttributes).length > 0;
