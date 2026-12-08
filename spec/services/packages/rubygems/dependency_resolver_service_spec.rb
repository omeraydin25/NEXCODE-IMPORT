# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Packages::Rubygems::DependencyResolverService, feature_category: :package_registry do
  let_it_be(:project) { create(:project, :private) }
  let_it_be(:package) { create(:rubygems_package, without_package_files: true, project: project) }
  let_it_be(:user) { create(:user) }

  let(:gem_name) { package.name }
  let(:service) { described_class.new(project, user, gem_name: gem_name) }

  describe '#execute' do
    subject(:resolve_result) { service.execute }

    context 'with a user without access' do
      it 'returns a service error' do
        expect(resolve_result.error?).to be(true)
        expect(resolve_result.message).to eq('forbidden')
      end
    end

    context 'with a user with access' do
      before_all do
        project.add_developer(user)
      end

      context 'when no package is found' do
        let(:gem_name) { nil }

        it 'returns a service error', :aggregate_failures do
          expect(resolve_result.error?).to be(true)
          expect(resolve_result.message).to eq("#{gem_name} not found")
        end
      end

      context 'with a package without dependencies' do
        it 'returns an empty dependencies array' do
          expected_result = [{
            name: package.name,
            number: package.version,
            platform: described_class::DEFAULT_PLATFORM,
            dependencies: []
          }]

          expect(resolve_result.payload).to eq(expected_result)
        end
      end

      context 'with a package with dependencies' do
        let(:dependency_link) { create(:packages_dependency_link, :rubygems, package: package) }
        let(:dependency_link2) { create(:packages_dependency_link, :rubygems, package: package) }
        let(:dependency_link3) { create(:packages_dependency_link, :rubygems, package: package) }

        it 'returns a set of dependencies' do
          expected_result = [{
            name: package.name,
            number: package.version,
            platform: described_class::DEFAULT_PLATFORM,
            dependencies: [
              [dependency_link.dependency.name, dependency_link.dependency.version_pattern],
              [dependency_link2.dependency.name, dependency_link2.dependency.version_pattern],
              [dependency_link3.dependency.name, dependency_link3.dependency.version_pattern]
            ]
          }]

          expect(resolve_result.payload).to eq(expected_result)
        end
      end

      context 'with a package with multiple versions' do
        let(:dependency_link) { create(:packages_dependency_link, :rubygems, package: package) }
        let(:dependency_link2) { create(:packages_dependency_link, :rubygems, package: package) }
        let(:dependency_link3) { create(:packages_dependency_link, :rubygems, package: package) }
        let(:package2) do
          create(:rubygems_package, without_package_files: true, project: project, name: package.name, version: '9.9.9')
        end

        let(:dependency_link4) { create(:packages_dependency_link, :rubygems, package: package2) }

        it 'returns a set of dependencies' do
          expected_result = [{
            name: package.name,
            number: package.version,
            platform: described_class::DEFAULT_PLATFORM,
            dependencies: [
              [dependency_link.dependency.name, dependency_link.dependency.version_pattern],
              [dependency_link2.dependency.name, dependency_link2.dependency.version_pattern],
              [dependency_link3.dependency.name, dependency_link3.dependency.version_pattern]
            ]
          }, {
            name: package2.name,
            number: package2.version,
            platform: described_class::DEFAULT_PLATFORM,
            dependencies: [
              [dependency_link4.dependency.name, dependency_link4.dependency.version_pattern]
            ]
          }]

          expect(resolve_result.payload).to match_array(expected_result)
        end
      end
    end
  end
end
