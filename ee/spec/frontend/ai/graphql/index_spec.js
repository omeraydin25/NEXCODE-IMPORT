import VueApollo from 'vue-apollo';
import createDefaultClient from '~/lib/graphql';
import { duoChatApolloErrorLink } from 'ee/ai/duo_agentic_chat/observability/apollo_error_link';
import { cacheConfig, createApolloProvider } from 'ee/ai/graphql';

jest.mock('~/lib/graphql');
jest.mock('vue-apollo');

describe('AI GraphQL Configuration', () => {
  beforeEach(() => {
    jest.clearAllMocks();
  });

  describe('cacheConfig', () => {
    it('has the correct structure', () => {
      expect(cacheConfig).toMatchObject({
        typePolicies: {
          Query: {
            fields: {
              isMaximized: {
                read: expect.any(Function),
              },
            },
          },
        },
      });
    });

    it('does not include activeTab in type policies', () => {
      expect(cacheConfig.typePolicies.Query.fields.activeTab).toBeUndefined();
    });

    it('disables AiAdditionalContext normalisation so per-message context items do not collide by id', () => {
      // AiAdditionalContext.id is a discriminator constant
      // ("page-context", "agents-md-user-instructions", ...) repeated across
      // messages — normalising would let one message's metadata overwrite
      // another's in the cache.
      expect(cacheConfig.typePolicies.AiAdditionalContext).toEqual({ keyFields: false });
    });
  });

  describe('createApolloProvider', () => {
    let mockClient;

    beforeEach(() => {
      mockClient = { query: jest.fn() };
      createDefaultClient.mockReturnValue(mockClient);
      VueApollo.mockImplementation(function MockVueApollo(config) {
        this.defaultClient = config.defaultClient;
      });
    });

    describe('apollo provider creation', () => {
      let provider;

      beforeEach(() => {
        provider = createApolloProvider();
      });

      it('calls createDefaultClient with cacheConfig and the Sentry error link', () => {
        expect(createDefaultClient).toHaveBeenCalledWith(
          {},
          { cacheConfig, links: [duoChatApolloErrorLink] },
        );
      });

      it('creates VueApollo instance with defaultClient', () => {
        expect(VueApollo).toHaveBeenCalledWith({ defaultClient: mockClient });
      });

      it('returns VueApollo instance', () => {
        expect(provider).toBeInstanceOf(VueApollo);
        expect(provider.defaultClient).toBe(mockClient);
      });
    });
  });
});
