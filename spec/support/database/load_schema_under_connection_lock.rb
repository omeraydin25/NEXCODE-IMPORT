# frozen_string_literal: true

# A thread inside a transaction holds the pinned connection's lock and then needs a model's schema monitor, while
# another thread holds that monitor and waits for the lock to read the columns: https://github.com/rails/rails/issues/51871
# Taking the connection lock first keeps the order the same in every thread.
unless ActiveRecord::Base.respond_to?(:load_schema) && ActiveRecord::Base.respond_to?(:schema_loaded?, true)
  raise 'ActiveRecord::ModelSchema#load_schema or #schema_loaded? no longer exists. ' \
    'See spec/support/database/load_schema_under_connection_lock.rb'
end

module Database
  module LoadSchemaUnderConnectionLock
    def load_schema
      return super if schema_loaded?

      connection_pool.with_connection { |connection| connection.lock.synchronize { super } }
    end
  end
end

ActiveRecord::Base.singleton_class.prepend(Database::LoadSchemaUnderConnectionLock) # rubocop:disable Database/MultipleDatabases -- covers models outside ApplicationRecord, such as Geo::TrackingBase
