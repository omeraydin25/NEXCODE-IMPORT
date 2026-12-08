# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Resolvers::Analytics::Aggregation::EngineResolver, feature_category: :value_stream_management do
  let_it_be(:organization) { create(:organization) }
  let_it_be(:group) { create(:group, organization: organization) }
  let_it_be(:subgroup) { create(:group, parent: group, organization: organization) }
  let_it_be(:other_group) { create(:group, organization: organization) }
  let_it_be(:project) { create(:project, group: subgroup) }
  let_it_be(:other_project) { create(:project, group: other_group) }
  let_it_be(:user) { create(:user) }

  let(:engine) { double('engine') } # rubocop:disable RSpec/VerifiedDoubles -- engine classes are built dynamically
  let(:resolver_class) do
    Class.new(Resolvers::Analytics::Aggregation::EngineResolver::BaseEngineResolver).tap do |klass|
      klass.engine = engine
      klass.resource_ability = :read_ci_cd_analytics
    end
  end

  let(:query_context) { double.as_null_object }
  let(:access_token) { instance_double(PersonalAccessToken) }

  subject(:resolver) { resolver_class.new(object: parent, context: query_context, field: nil) }

  before do
    allow(query_context).to receive(:[]).with(:current_user).and_return(user)
    allow(query_context).to receive(:[]).with(:access_token).and_return(access_token)
    allow(Ability).to receive(:allowed?).and_call_original
    allow(Ability).to receive(:allowed?).with(user, :read_ci_cd_analytics, anything).and_return(true)
    allow(engine).to receive(:prepare_base_aggregation_scope) { |sources| sources }
  end

  describe '#engine_context' do
    let(:parent) { group }

    it 'provides the prepared scope, current user, and authorized sources' do
      allow(engine).to receive(:prepare_base_aggregation_scope).with([group]).and_return(:prepared_scope)

      expect(resolver.send(:engine_context, {})).to eq(
        scope: :prepared_scope,
        current_user: user,
        authorization_resources: [group]
      )
    end
  end

  describe '#base_scope_options' do
    let(:parent) { group }

    it 'is empty and runs no queries without workforce units' do
      expect { expect(resolver.send(:base_scope_options, {})).to eq({}) }.not_to exceed_all_query_limit(0)
    end

    it 'runs no workforce queries when the scope has group paths but no workforce units' do
      arguments = { descendants_scope: { group_full_paths: [subgroup.full_path] } }

      expect(Workforce::ResolveUnitUsersService).not_to receive(:new)
      expect(resolver.send(:base_scope_options, arguments)).to eq({})
    end

    context 'with an empty list of workforce units' do
      let(:response) { ServiceResponse.success(payload: { user_ids: [] }) }
      let(:service) { instance_double(Workforce::ResolveUnitUsersService, execute: response) }

      it 'selects no users instead of lifting the filter' do
        allow(Workforce::ResolveUnitUsersService).to receive(:new).and_return(service)
        stub_current_organization(organization)

        expect(resolver.send(:base_scope_options, { descendants_scope: { workforce_unit_ids: [] } }))
          .to eq(user_ids: [])
      end
    end

    context 'with workforce units' do
      let(:unit_gids) { [Gitlab::GlobalId.build(model_name: 'Workforce::Unit', id: 1)] }
      let(:arguments) { { descendants_scope: { workforce_unit_ids: unit_gids } } }
      let(:service) { instance_double(Workforce::ResolveUnitUsersService, execute: response) }

      before do
        allow(Workforce::ResolveUnitUsersService).to receive(:new)
          .with(user, unit_gids, organization: organization, token_authorizer: an_instance_of(Method))
          .and_return(service)
        stub_current_organization(organization)
      end

      context 'when the units resolve to users' do
        let(:response) { ServiceResponse.success(payload: { user_ids: [5, 6] }) }

        it 'passes the user ids to the engine scope' do
          expect(resolver.send(:base_scope_options, arguments)).to eq(user_ids: [5, 6])
        end
      end

      context 'when a unit is not accessible' do
        let(:response) { ServiceResponse.error(message: 'not accessible: x', reason: :not_accessible) }

        it 'raises a resource not available error' do
          expect { resolver.send(:base_scope_options, arguments) }
            .to raise_error(Gitlab::Graphql::Errors::ResourceNotAvailable, 'not accessible: x')
        end
      end

      context 'when the units resolve to too many users' do
        let(:response) { ServiceResponse.error(message: 'more than 1000 users', reason: :too_many_users) }

        it 'raises an argument error with a stable code' do
          expect { resolver.send(:base_scope_options, arguments) }
            .to raise_error(Gitlab::Graphql::Errors::ArgumentError, 'more than 1000 users') { |error|
              expect(error.extensions).to eq(code: 'WORKFORCE_UNIT_USER_LIMIT_EXCEEDED')
            }
        end
      end
    end
  end

  describe '#aggregation_sources' do
    context 'with a group parent' do
      let(:parent) { group }

      it 'defaults to the group itself when no sources are requested' do
        expect(resolver.send(:aggregation_sources, {})).to eq([group])
      end

      it 'resolves groups and projects from the group hierarchy' do
        scope = resolver.send(:aggregation_sources,
          { descendants_scope: { group_full_paths: [subgroup.full_path], project_full_paths: [project.full_path] } })

        expect(scope).to contain_exactly(subgroup, project)
      end

      it 'reports sources outside the group hierarchy as inaccessible' do
        expect do
          resolver.send(:aggregation_sources, { descendants_scope: { group_full_paths: [other_group.full_path] } })
        end.to raise_error(Gitlab::Graphql::Errors::ResourceNotAvailable, /#{Regexp.escape(other_group.full_path)}/)
      end

      it 'reports projects outside the group hierarchy as inaccessible' do
        expect do
          resolver.send(:aggregation_sources, { descendants_scope: { project_full_paths: [other_project.full_path] } })
        end.to raise_error(Gitlab::Graphql::Errors::ResourceNotAvailable, /#{Regexp.escape(other_project.full_path)}/)
      end
    end

    context 'with a project parent' do
      let(:parent) { project }

      it 'always scopes to the project itself' do
        expect(resolver.send(:aggregation_sources, {})).to eq([project])
      end

      it 'rejects source arguments' do
        expect do
          resolver.send(:aggregation_sources, { descendants_scope: { group_full_paths: [group.full_path] } })
        end.to raise_error(Gitlab::Graphql::Errors::ArgumentError,
          'groupFullPaths and projectFullPaths arguments are not supported at project level')
      end
    end

    context 'with an organization parent' do
      let(:parent) { organization }

      it 'defaults to the organization itself when no sources are requested' do
        expect(resolver.send(:aggregation_sources, {})).to eq([organization])
      end

      context 'when the user cannot read analytics of the whole organization' do
        let(:sources_concern) { Analytics::Aggregation::ResolvesAggregationSources }

        before do
          allow(Ability).to receive(:allowed?).with(user, :read_ci_cd_analytics, organization).and_return(false)
        end

        it 'raises a resource not available error when the user has no top-level groups' do
          expect do
            resolver.send(:aggregation_sources, {})
          end.to raise_error(Gitlab::Graphql::Errors::ResourceNotAvailable,
            /No top-level groups with accessible analytics found/)
        end

        context 'when the user is a member of top-level groups' do
          let_it_be(:foreign_group) { create(:group, organization: create(:organization)) }

          before_all do
            [group, subgroup, other_group, foreign_group].each { |g| g.add_reporter(user) }
          end

          it 'defaults to the top-level groups of the organization' do
            expect(resolver.send(:aggregation_sources, {})).to contain_exactly(group, other_group)
          end

          it 'skips groups where the user cannot read the analytics' do
            allow(Ability).to receive(:allowed?).with(user, :read_ci_cd_analytics, other_group).and_return(false)

            expect(resolver.send(:aggregation_sources, {})).to eq([group])
          end

          it 'passes the engine finder params to the implicit sources finder' do
            resolver_class.implicit_sources_finder_params = { with_duo_agent_platform_enabled: true }

            expect(::Analytics::Aggregation::ImplicitSourcesFinder).to receive(:new)
              .with(user, { organization: organization, with_duo_agent_platform_enabled: true })
              .and_call_original

            resolver.send(:aggregation_sources, {})
          end

          it 'raises an argument error when more groups qualify than the source limit' do
            stub_const("#{sources_concern}::MAX_SOURCES", 1)

            expect do
              resolver.send(:aggregation_sources, {})
            end.to raise_error(Gitlab::Graphql::Errors::ArgumentError, /Too many top-level groups to aggregate/)
          end

          it 'raises an argument error when there are more candidates than the scan limit' do
            stub_const("#{sources_concern}::IMPLICIT_SOURCE_CANDIDATES_LIMIT", 1)

            expect do
              resolver.send(:aggregation_sources, {})
            end.to raise_error(Gitlab::Graphql::Errors::ArgumentError, /Too many top-level groups to aggregate/)
          end
        end

        it 'still resolves explicit sources' do
          scope = resolver.send(:aggregation_sources, { descendants_scope: { group_full_paths: [group.full_path] } })

          expect(scope).to eq([group])
        end
      end

      it 'resolves groups and projects across the organization' do
        scope = resolver.send(:aggregation_sources,
          { descendants_scope: { group_full_paths: [group.full_path, other_group.full_path],
                                 project_full_paths: [other_project.full_path] } })

        expect(scope).to contain_exactly(group, other_group, other_project)
      end

      context 'when a group belongs to another organization' do
        let_it_be(:foreign_group) { create(:group, organization: create(:organization)) }

        it 'reports the group as inaccessible' do
          expect do
            resolver.send(:aggregation_sources, { descendants_scope: { group_full_paths: [foreign_group.full_path] } })
          end.to raise_error(Gitlab::Graphql::Errors::ResourceNotAvailable, /#{Regexp.escape(foreign_group.full_path)}/)
        end
      end
    end
  end
end
