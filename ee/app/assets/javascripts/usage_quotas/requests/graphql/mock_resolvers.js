// Local resolver for the `@client` requests usage, until the GraphQL API in
// https://gitlab.com/gitlab-org/gitlab/-/work_items/644159 serves it.
import { getMockRequestsUsage } from '../mock_data';

export const createMockResolvers = (getUsage = getMockRequestsUsage) => ({
  Query: {
    requestsUsage: () => getUsage(),
  },
});

export const mockResolvers = createMockResolvers();
