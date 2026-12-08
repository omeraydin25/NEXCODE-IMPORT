# frozen_string_literal: true

require 'rubocop_spec_helper'
require_relative '../../../../rubocop/cop/gitlab/package_metadata_boundary'

RSpec.describe RuboCop::Cop::Gitlab::PackageMetadataBoundary, feature_category: :software_composition_analysis do
  it 'registers an offense for a PMDB model' do
    expect_offense(<<~RUBY)
      PackageMetadata::CveEnrichment.by_cves(cves)
      ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ `PackageMetadata::CveEnrichment` referenced outside PMDB. [...]
      ::PackageMetadata::Package.for_components(components)
      ^^^^^^^^^^^^^^^^^^^^^^^^^^ `PackageMetadata::Package` referenced outside PMDB. [...]
    RUBY
  end

  it 'registers an offense for a PMDB finder' do
    expect_offense(<<~RUBY)
      PackageMetadata::MalwareAdvisoriesFinder.new(name: name).execute
      ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ `PackageMetadata::MalwareAdvisoriesFinder` referenced outside PMDB. [...]
    RUBY
  end

  it 'registers an offense for the published versions model' do
    expect_offense(<<~RUBY)
      PackageMetadata::PublishedVersion.first
      ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ `PackageMetadata::PublishedVersion` referenced outside PMDB. [...]
    RUBY
  end

  it 'registers an offense for the data store internals' do
    expect_offense(<<~RUBY)
      PackageMetadata::DataStore::Queries::PublishedVersions.published_versions(purl_type, pairs)
      ^^^^^^^^^^^^^^^^^^^^^^^^^^ `PackageMetadata::DataStore` referenced outside PMDB. [...]
    RUBY
  end

  it 'registers an offense for an association class name' do
    expect_offense(<<~RUBY)
      belongs_to :cve_enrichment, class_name: 'PackageMetadata::CveEnrichment'
                                              ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ `PackageMetadata::CveEnrichment` referenced outside PMDB. [...]
    RUBY
  end

  it 'registers an offense for nested PMDB constants' do
    expect_offense(<<~RUBY)
      PackageMetadata::Ingestion::Sync.new.execute
      ^^^^^^^^^^^^^^^^^^^^^^^^^^ `PackageMetadata::Ingestion` referenced outside PMDB. [...]
      has_many :versions, class_name: '::PackageMetadata::DataStore::Version'
                                      ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ `PackageMetadata::DataStore` referenced outside PMDB. [...]
    RUBY
  end

  it 'registers an offense for the API and the sync wiring' do
    expect_offense(<<~RUBY)
      PackageMetadata::API.package_versions(keys)
      ^^^^^^^^^^^^^^^^^^^^ `PackageMetadata::API` referenced outside PMDB. [...]
      ::PackageMetadata::SyncConfiguration.permitted_purl_types
      ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ `PackageMetadata::SyncConfiguration` referenced outside PMDB. [...]
      self.name == 'PackageMetadata::ApplicationRecord'
                   ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ `PackageMetadata::ApplicationRecord` referenced outside PMDB. [...]
    RUBY
  end

  it 'does not register an offense for other namespaces' do
    expect_no_offenses(<<~RUBY)
      Vulnerabilities::Advisory.find(id)
      Types::PackageMetadata::AdvisoryType
      Package.find(id)
    RUBY
  end

  it 'does not register an offense for other strings' do
    expect_no_offenses(<<~'RUBY')
      name = 'PackageMetadata::CveEnrichment is internal'
      magic = "\x1F\x8B".b
      default = "\x80"
    RUBY
  end
end
