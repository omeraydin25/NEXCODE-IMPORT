# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Repositories::OrganizationScopedUrlConstraint, feature_category: :source_code_management do
  let_it_be(:organization) { create(:organization) }
  let_it_be(:project) { create(:project, organization: organization) }
  let_it_be(:prefixed_project, freeze: false) { create(:project, organization: organization) }
  let_it_be(:prefixed_path) { "o/#{organization.path}/#{prefixed_project.full_path}" }
  let_it_be(:group) { create(:group, organization: organization) }
  let_it_be(:prefixed_group, freeze: false) { create(:group, organization: organization) }
  let_it_be(:prefixed_group_path) { "o/#{organization.path}/#{prefixed_group.path}" }

  # Nothing writes prefixed routes yet, so set them up directly.
  before_all do
    prefixed_project.route.update!(path: prefixed_path)
    prefixed_project.reload
    prefixed_group.route.update!(path: prefixed_group_path)
  end

  subject(:constraint) { described_class.new }

  describe '#matches?' do
    def matches?(repository_path)
      env = Rack::MockRequest.env_for("/#{repository_path}/info/refs", method: 'GET')
      request = ActionDispatch::Request.new(env)
      request.path_parameters = { repository_path: repository_path }

      constraint.matches?(request)
    end

    context 'with a path that is not organization-scoped' do
      it 'matches an existing repository' do
        expect(matches?("#{project.full_path}.git")).to be(true)
      end

      # The container lookup belongs to the controller, which answers 404.
      it 'matches a repository that does not exist' do
        expect(matches?('does-not/exist.git')).to be(true)
      end

      it 'does not query the database' do
        repository_path = "#{project.full_path}.git"

        expect { matches?(repository_path) }.not_to exceed_query_limit(0)
      end
    end

    context 'with an organization-scoped path' do
      it 'matches a container whose own route path carries the prefix' do
        expect(matches?("#{prefixed_path}.git")).to be(true)
      end

      it 'matches the wiki of such a container' do
        expect(matches?("#{prefixed_path}.wiki.git")).to be(true)
      end

      it 'does not match the legacy scoped URL of a container without the prefix' do
        expect(matches?("o/#{organization.path}/#{project.full_path}.git")).to be(false)
      end

      it 'does not match a path without the trailing .git' do
        expect(matches?("o/#{organization.path}/#{project.full_path}")).to be(false)
      end

      it 'does not match a container that does not exist' do
        expect(matches?("o/#{organization.path}/does-not/exist.git")).to be(false)
      end

      context 'with a project that does not exist yet' do
        it 'matches when the namespace carries the prefix, so a push can create the project' do
          expect(matches?("#{prefixed_group_path}/new.git")).to be(true)
        end

        it 'matches such a path without the trailing .git' do
          expect(matches?("#{prefixed_group_path}/new")).to be(true)
        end

        it 'does not match the legacy scoped URL of a namespace without the prefix' do
          expect(matches?("o/#{organization.path}/#{group.path}/new.git")).to be(false)
        end
      end
    end
  end

  describe '#matches_without_database?' do
    def matches_without_database?(repository_path)
      env = Rack::MockRequest.env_for("/#{repository_path}/info/refs", method: 'GET')
      request = ActionDispatch::Request.new(env)
      request.path_parameters = { repository_path: repository_path }

      constraint.matches_without_database?(request)
    end

    it 'matches a path that is not organization-scoped' do
      expect(matches_without_database?("#{project.full_path}.git")).to be(true)
    end

    it 'reports an organization-scoped path as undecidable' do
      expect(matches_without_database?("#{prefixed_path}.git")).to be_nil
      expect(matches_without_database?("o/#{organization.path}/does-not/exist.git")).to be_nil
    end

    it 'does not query the database' do
      paths = ["#{project.full_path}.git", "#{prefixed_path}.git"]

      expect { paths.each { |path| matches_without_database?(path) } }.not_to exceed_query_limit(0)
    end
  end
end
