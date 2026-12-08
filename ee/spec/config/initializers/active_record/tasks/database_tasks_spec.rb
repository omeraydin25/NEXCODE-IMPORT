# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ActiveRecord::Tasks::DatabaseTasks, feature_category: :database do
  it 'does not raise an error' do
    expect { described_class.migrate_status }.not_to raise_error
  end

  it 'exits when the schema migrations table does not exist' do
    schema_migration = instance_double(ActiveRecord::SchemaMigration, table_exists?: false)
    connection_pool = instance_double(ActiveRecord::ConnectionAdapters::ConnectionPool,
      schema_migration: schema_migration)
    allow(described_class).to receive(:connection_pool).and_return(connection_pool)

    expect { described_class.migrate_status }
      .to raise_error(SystemExit) { |error| expect(error.status).to eq(1) }
      .and output(/Schema migrations table does not exist yet/).to_stderr
  end

  describe '.status_with_milestones' do
    let(:missing_version) { 20990101000000 }

    before do
      ApplicationRecord.connection.execute(<<~SQL)
        INSERT INTO schema_migrations (version)
        VALUES (#{ApplicationRecord.connection.quote(missing_version.to_s)})
      SQL
    end

    after do
      ApplicationRecord.connection.execute(<<~SQL)
        DELETE FROM schema_migrations
        WHERE version = (#{ApplicationRecord.connection.quote(missing_version.to_s)})
      SQL
    end

    it 'includes migrated versions without matching migration files' do
      expect(described_class.status_with_milestones).to include([
        'up',
        missing_version.to_s,
        '',
        '',
        '********** NO FILE **********'
      ])
    end
  end
end
