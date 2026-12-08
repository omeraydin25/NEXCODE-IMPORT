# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Mutations::BaseMutation, feature_category: :permissions do
  include GraphqlHelpers

  let_it_be(:user) { create(:user) }

  describe 'a mutation that checks the token per target' do
    let(:mutation_class) do
      Class.new(described_class) do
        graphql_name 'PerTargetTest'

        authorize_granular_token permissions: :read_wiki, boundary_type: :project, per_target: true

        argument :check, GraphQL::Types::String, required: false

        def resolve(check: nil)
          case check
          when 'all' then authorize_granular_token_targets!([])
          when 'one' then return { errors: [], permitted: granular_token_permits?(Project.new) }
          end

          { errors: [] }
        end
      end
    end

    let(:mutation) { mutation_class.new(object: nil, context: query_context(user: user), field: nil) }

    it 'resolves when the targets were checked' do
      expect(mutation.call_resolve({ check: 'all' })).to eq({ errors: [] })
    end

    it 'resolves when a target was checked with granular_token_permits?' do
      expect(mutation.call_resolve({ check: 'one' })).to eq({ errors: [], permitted: true })
    end

    it 'raises when the targets were never checked' do
      expect { mutation.call_resolve({}) }
        .to raise_error(/declares `per_target: true` but never checked the token/)
    end

    describe '#authorize_granular_token_targets!' do
      let_it_be(:group) { create(:group) }
      let_it_be(:projects) { create_list(:project, 3, group: group) }
      let_it_be(:token_user) { create(:user, developer_of: group) }
      let_it_be(:pat) do
        create(:granular_pat, user: token_user, boundary: ::Authz::Boundary.for(group), permissions: [:read_wiki])
      end

      def check_targets(targets)
        context = query_context(user: token_user).tap { |ctx| ctx[:access_token] = pat }
        mutation_class.new(object: nil, context: context, field: nil)
          .authorize_granular_token_targets!(Project.id_in(targets))
      end

      it 'does not run a query per target project' do
        control = ActiveRecord::QueryRecorder.new { check_targets(projects.first(1)) }

        expect { check_targets(projects) }.not_to exceed_query_limit(control)
      end
    end
  end
end
