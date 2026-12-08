import { defineTemplateBodyVisitor } from './utils/eslint_parsing_utils.mjs';

const MOUNT_CONTRACT_URL =
  'https://handbook.gitlab.com/handbook/engineering/architecture/design-documents/mfe_platform/decisions/006_mount_contract/';

const FIX = `Read it in the mount entry point and pass it down through props or provide. See ${MOUNT_CONTRACT_URL}.`;

export const MESSAGES = {
  gon: `Do not read \`gon\` outside the mount entry point. ${FIX}`,
  dataset: `Do not read \`dataset\` outside the mount entry point. ${FIX}`,
  documentQuery: `Do not query the page with \`document.{{ method }}\` outside the mount entry point. ${FIX}`,
  glFeatures: `Do not read \`glFeatures\` outside the mount entry point. ${FIX}`,
};

const DOCUMENT_QUERY_METHODS =
  /^(querySelector|querySelectorAll|getElementById|getElementsByClassName|getElementsByTagName|getElementsByName)$/;

/**
 * Under the MFE mount contract, an app gets everything from the page at mount
 * time. Which files count as the mount entry point is set in `eslint.config.mjs`,
 * which leaves them out of this rule.
 */
export const mfeNoHostGlobals = {
  meta: {
    type: 'problem',
    docs: {
      description:
        'disallow reading gon, dataset, glFeatures or querying the document outside the mount entry point',
      url: MOUNT_CONTRACT_URL,
    },
    messages: MESSAGES,
    schema: [],
  },
  create(context) {
    const glFeaturesInTemplate = (node) => context.report({ node, messageId: 'glFeatures' });

    return defineTemplateBodyVisitor(
      context,
      {
        'Identifier[name="glFeatures"]': glFeaturesInTemplate,
      },
      {
        'MemberExpression[computed=false][property.name="dataset"]': (node) =>
          context.report({ node, messageId: 'dataset' }),
        'MemberExpression[computed=false][object.name="window"][property.name="gon"]': (node) =>
          context.report({ node, messageId: 'gon' }),
        'MemberExpression[computed=false][property.name="glFeatures"]': (node) =>
          context.report({ node, messageId: 'glFeatures' }),
        'MemberExpression[computed=false][object.name="document"]': (node) => {
          if (DOCUMENT_QUERY_METHODS.test(node.property.name)) {
            context.report({
              node,
              messageId: 'documentQuery',
              data: { method: node.property.name },
            });
          }
        },
        'Program:exit': () => {
          // `gon` is a configured global, so its reads resolve to the global
          // variable; without that config they stay unresolved in `through`.
          const { globalScope } = context.sourceCode.scopeManager;
          const references = [
            ...(globalScope.set.get('gon')?.references ?? []),
            ...globalScope.through.filter((ref) => ref.identifier.name === 'gon'),
          ];

          references.forEach((ref) => context.report({ node: ref.identifier, messageId: 'gon' }));
        },
      },
    );
  },
};
