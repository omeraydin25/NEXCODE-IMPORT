# frozen_string_literal: true

require 'rubocop_spec_helper'
require_relative '../../../../rubocop/cop/gitlab/package_metadata_data_store'

RSpec.describe RuboCop::Cop::Gitlab::PackageMetadataDataStore, feature_category: :software_composition_analysis do
  it 'registers an offense for a bulk write on a model' do
    expect_offense(<<~RUBY)
      PackageMetadata::Advisory.bulk_upsert!(advisories)
                                ^^^^^^^^^^^^ Write PMDB tables through a `PackageMetadata::DataStore` module. [...]
      ::PackageMetadata::Package.upsert_all(rows)
                                 ^^^^^^^^^^ Write PMDB tables through a `PackageMetadata::DataStore` module. [...]
    RUBY
  end

  it 'registers an offense for a single-row write on a model' do
    expect_offense(<<~RUBY)
      PackageMetadata::Advisory.create!(attrs)
                                ^^^^^^^ Write PMDB tables through a `PackageMetadata::DataStore` module. [...]
      PackageMetadata::Advisory.insert(attrs)
                                ^^^^^^ Write PMDB tables through a `PackageMetadata::DataStore` module. [...]
      PackageMetadata::Checkpoint.find_or_create_by!(attrs)
                                  ^^^^^^^^^^^^^^^^^^ Write PMDB tables through a `PackageMetadata::DataStore` module. [...]
      PackageMetadata::Package.update_counters(id, count: 1)
                               ^^^^^^^^^^^^^^^ Write PMDB tables through a `PackageMetadata::DataStore` module. [...]
    RUBY
  end

  it 'registers an offense for a write on a scope' do
    expect_offense(<<~RUBY)
      PackageMetadata::Checkpoint.where(data_type: 'licenses').delete_all
                                                               ^^^^^^^^^^ Write PMDB tables through a `PackageMetadata::DataStore` module. [...]
      PackageMetadata::Checkpoint.where(attrs).first_or_create
                                               ^^^^^^^^^^^^^^^ Write PMDB tables through a `PackageMetadata::DataStore` module. [...]
      PackageMetadata::Checkpoint.where(attrs).delete_by(id: ids)
                                               ^^^^^^^^^ Write PMDB tables through a `PackageMetadata::DataStore` module. [...]
    RUBY
  end

  it 'registers an offense for a write through safe navigation' do
    expect_offense(<<~RUBY)
      PackageMetadata::Checkpoint.find_by(data_type: 'licenses')&.delete_all
                                                                  ^^^^^^^^^^ Write PMDB tables through a `PackageMetadata::DataStore` module. [...]
    RUBY
  end

  it 'registers an offense for a transaction on a model' do
    expect_offense(<<~RUBY)
      PackageMetadata::ApplicationRecord.transaction { write }
                                         ^^^^^^^^^^^ Write PMDB tables through a `PackageMetadata::DataStore` module. [...]
    RUBY
  end

  it 'registers an offense for a bare transaction or one on a connection' do
    expect_offense(<<~RUBY)
      transaction { write }
      ^^^^^^^^^^^ Write PMDB tables through a `PackageMetadata::DataStore` module. [...]
      connection.transaction { write }
                 ^^^^^^^^^^^ Write PMDB tables through a `PackageMetadata::DataStore` module. [...]
    RUBY
  end

  it 'registers an offense for raw SQL on a connection' do
    expect_offense(<<~RUBY)
      ApplicationRecord.connection.execute(sql)
                                   ^^^^^^^ Write PMDB tables through a `PackageMetadata::DataStore` module. [...]
      connection.exec_query(sql)
                 ^^^^^^^^^^ Write PMDB tables through a `PackageMetadata::DataStore` module. [...]
      ApplicationRecord.connection.insert(sql)
                                   ^^^^^^ Write PMDB tables through a `PackageMetadata::DataStore` module. [...]
      ApplicationRecord.connection.truncate(table)
                                   ^^^^^^^^ Write PMDB tables through a `PackageMetadata::DataStore` module. [...]
    RUBY
  end

  it 'does not register an offense for a write on a loaded record or a local relation' do
    expect_no_offenses(<<~RUBY)
      checkpoint.update(sequence: 1)
      update(sequence: 1)
      package.destroy
      checkpoints.delete_all
      PackageMetadata::Checkpoint.find_by(data_type: 'licenses').update(sequence: 1)
    RUBY
  end

  it 'does not register an offense for a data object factory' do
    expect_no_offenses(<<~RUBY)
      PackageMetadata::AffectedPackageDataObject.create(package_hash, purl_type)
    RUBY
  end

  it 'does not register an offense for reads' do
    expect_no_offenses(<<~RUBY)
      PackageMetadata::Package.where(name: name).to_a
      PackageMetadata::Checkpoint.find_by(data_type: 'licenses')
    RUBY
  end

  it 'does not register an offense for a write through a DataStore module' do
    expect_no_offenses(<<~RUBY)
      DataStore::PackageVersions.upsert(data)
      ::PackageMetadata::DataStore::PackageVersions.upsert(data)
    RUBY
  end

  it 'registers an offense for a write on a scope of a DataStore constant' do
    expect_offense(<<~RUBY)
      DataStore::PackageVersions.where(attrs).delete_all
                                              ^^^^^^^^^^ Write PMDB tables through a `PackageMetadata::DataStore` module. [...]
    RUBY
  end

  it 'does not register an offense for the DataStore transaction helper' do
    expect_no_offenses(<<~RUBY)
      pm_transaction { upsert_versions(versions) }
      checkpoint.transaction { write }
    RUBY
  end
end
