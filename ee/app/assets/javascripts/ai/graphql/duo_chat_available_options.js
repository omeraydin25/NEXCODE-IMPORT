import duoChatAvailableQuery from './duo_chat_available.query.graphql';

export const duoChatAvailableApolloOptions = {
  query: duoChatAvailableQuery,
  update(data) {
    return data?.currentUser?.duoChatAvailable ?? false;
  },
  error() {
    this.duoChatAvailable = false;
  },
};
