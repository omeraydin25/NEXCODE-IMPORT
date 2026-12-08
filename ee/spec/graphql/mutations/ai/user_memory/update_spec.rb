# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Mutations::Ai::UserMemory::Update, feature_category: :duo_agent_platform do
  include GraphqlHelpers

  let_it_be(:user) { create(:user) }
  let_it_be(:group) { create(:group) }

  subject(:mutation) { described_class.new(object: nil, context: query_context(user: user), field: nil) }

  before_all do
    group.add_developer(user)
  end

  before do
    stub_saas_features(gitlab_com_subscriptions: true)
  end

  describe '#resolve' do
    let(:namespace_id) { group.to_global_id }

    context 'when feature flag is enabled' do
      it 'creates a new user memory' do
        result = mutation.resolve(namespace_id: namespace_id, content: 'my preferences')

        expect(result[:errors]).to be_empty
        expect(result[:user_memory].content).to eq('my preferences')
      end

      it 'clears memory when content is nil' do
        create(:namespace_ai_user_memory, user: user, namespace: group, content: 'old')

        result = mutation.resolve(namespace_id: namespace_id, content: nil)

        expect(result[:errors]).to be_empty
        expect(result[:user_memory]).to be_nil
        expect(Ai::NamespaceUserMemory.where(user: user, namespace: group)).not_to exist
      end

      context 'with invalid content' do
        let(:long_content) { 'a' * (Ai::UserMemoryable::MAX_CONTENT_LENGTH + 1) }

        it 'returns errors and no memory when none is stored' do
          result = mutation.resolve(namespace_id: namespace_id, content: long_content)

          expect(result[:errors]).not_to be_empty
          expect(result[:user_memory]).to be_nil
        end

        it 'returns errors and the stored memory when one exists' do
          create(:namespace_ai_user_memory, user: user, namespace: group, content: 'stored')

          result = mutation.resolve(namespace_id: namespace_id, content: long_content)

          expect(result[:errors]).not_to be_empty
          expect(result[:user_memory].content).to eq('stored')
        end
      end
    end

    context 'when user has no access to a private group' do
      let_it_be(:private_group) { create(:group, :private) }
      let(:namespace_id) { private_group.to_global_id }

      it 'raises resource not available' do
        expect do
          mutation.resolve(namespace_id: namespace_id, content: 'anything')
        end.to raise_error(Gitlab::Graphql::Errors::ResourceNotAvailable)
      end
    end

    context 'when user is not a member of a public group' do
      let_it_be(:public_group) { create(:group, :public) }
      let(:namespace_id) { public_group.to_global_id }

      it 'raises resource not available' do
        expect do
          mutation.resolve(namespace_id: namespace_id, content: 'anything')
        end.to raise_error(Gitlab::Graphql::Errors::ResourceNotAvailable)
      end
    end

    context 'when feature flag is disabled' do
      before do
        stub_feature_flags(duo_user_memory: false)
      end

      it 'raises resource not available' do
        expect do
          mutation.resolve(namespace_id: namespace_id, content: 'anything')
        end.to raise_error(Gitlab::Graphql::Errors::ResourceNotAvailable)
      end
    end

    context 'when namespace is a user namespace' do
      let_it_be(:user_namespace) { create(:user_namespace, owner: user) }
      let(:namespace_id) { user_namespace.to_global_id }

      it 'raises resource not available' do
        expect do
          mutation.resolve(namespace_id: namespace_id, content: 'anything')
        end.to raise_error(Gitlab::Graphql::Errors::ResourceNotAvailable)
      end
    end

    context 'when namespace does not exist' do
      let(:namespace_id) { ::Types::GlobalIDType[::Namespace].coerce_isolated_input("gid://gitlab/Namespace/#{non_existing_record_id}") }

      it 'raises resource not available' do
        expect do
          mutation.resolve(namespace_id: namespace_id, content: 'anything')
        end.to raise_error(Gitlab::Graphql::Errors::ResourceNotAvailable)
      end
    end

    context 'when user is not logged in' do
      subject(:mutation) { described_class.new(object: nil, context: query_context(user: nil), field: nil) }

      it 'raises resource not available' do
        expect do
          mutation.resolve(namespace_id: namespace_id, content: 'anything')
        end.to raise_error(Gitlab::Graphql::Errors::ResourceNotAvailable)
      end
    end
  end
end
