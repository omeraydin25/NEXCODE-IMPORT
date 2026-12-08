export const TEST_FUNCTIONS = new Set(['it', 'test', 'fit', 'xit', 'xtest']);

// Unwraps `it.only(...)`, `it.each(table)(...)` and `it.each`...`(...)` down to `it`.
export const getRootName = (node) => {
  if (node.type === 'Identifier') return node.name;
  if (node.type === 'MemberExpression') return getRootName(node.object);
  if (node.type === 'CallExpression') return getRootName(node.callee);
  if (node.type === 'TaggedTemplateExpression') return getRootName(node.tag);
  return null;
};
