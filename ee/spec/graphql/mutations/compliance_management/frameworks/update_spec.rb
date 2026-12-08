# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Mutations::ComplianceManagement::Frameworks::Update, feature_category: :compliance_management do
  include GraphqlHelpers

  let_it_be(:namespace) { create(:group) }
  let_it_be(:framework) { create(:compliance_framework, namespace: namespace) }

  let(:current_user) { create(:user) }
  let(:mutation) { described_class.new(object: nil, context: query_context, field: nil) }
  let(:params) do
    {
      name: 'New Name',
      description: 'New Description',
      color: '#AAAAA1'
    }
  end

  before do
    namespace.add_owner(current_user)
  end

  subject(:resolve_mutation) { mutation.resolve(id: global_id_of(framework), params: params) }

  context 'when feature is licensed' do
    before do
      stub_licensed_features(custom_compliance_frameworks: true)
    end

    context 'when parameters are valid' do
      it 'returns the new object' do
        response = resolve_mutation[:compliance_framework]

        expect(response.name).to eq('New Name')
        expect(response.description).to eq('New Description')
        expect(response.color).to eq('#AAAAA1')
      end

      it 'returns no errors' do
        expect(resolve_mutation[:errors]).to be_empty
      end

      context 'when current_user is not authorized to update framework' do
        before do
          namespace.members.all_owners.delete_all
        end

        it 'raises an error' do
          expect { resolve_mutation }.to raise_error(Gitlab::Graphql::Errors::ResourceNotAvailable)
        end
      end
    end

    context 'when parameters are invalid' do
      let(:params) do
        {
          name: '',
          description: '',
          color: 'AAAAA1'
        }
      end

      it 'does not change the framework attributes' do
        expect { resolve_mutation }
          .to not_change { framework.name }
          .and not_change { framework.description }
          .and not_change { framework.color }
      end

      it 'returns validation errors' do
        expect(resolve_mutation[:errors]).to contain_exactly(
          "Name can't be blank",
          "Description can't be blank",
          "Color must be a valid color code"
        )
      end
    end
  end
end
