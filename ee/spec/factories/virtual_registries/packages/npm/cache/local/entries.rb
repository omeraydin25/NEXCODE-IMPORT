# frozen_string_literal: true

FactoryBot.define do
  factory :virtual_registries_packages_npm_cache_local_entry,
    class: 'VirtualRegistries::Packages::Npm::Cache::Local::Entry' do
    transient do
      local_project { nil }
      # The upstream URL needs a persisted project, so it is created even when the entry is only built.
      resolved_local_project { local_project || create(:project) } # rubocop:disable RSpec/FactoryBot/InlineAssociation -- local entry doesn't have a project association
    end

    upstream do
      association :virtual_registries_packages_npm_upstream,
        :without_credentials,
        url: resolved_local_project.to_global_id.to_s
    end
    group { upstream.group }
    package_file do
      association(:package_file, package: association(:generic_package, project: resolved_local_project))
    end
    sequence(:relative_path) { |n| "/a/relative/path/test-#{n}.txt" }

    after(:build) do |entry, _|
      entry.upstream.registry_upstreams.each { |registry_upstream| registry_upstream.group = entry.group }
    end
  end
end
