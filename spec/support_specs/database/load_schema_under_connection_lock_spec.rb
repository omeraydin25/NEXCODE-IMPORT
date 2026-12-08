# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Database::LoadSchemaUnderConnectionLock, feature_category: :database do
  let(:model) do
    Class.new(ApplicationRecord) do
      self.table_name = 'users'

      def self.name
        'LoadSchemaUnderConnectionLockUser'
      end
    end
  end

  it 'does not deadlock when a thread holding the connection lock loads the schema another thread is loading' do
    connection = model.connection
    connection.schema_cache.clear_data_source_cache!(model.table_name)
    expect(connection.lock).not_to equal(ActiveSupport::Concurrency::NullLock)

    loader = nil
    holder = Thread.new do
      connection.lock.synchronize do
        loader = Thread.new { model.load_schema }
        Thread.pass until loader.stop?

        model.load_schema
      end
    end

    expect(holder.join(10)).to eq(holder)
    expect(loader.join(10)).to eq(loader)
    expect(model.columns_hash).to include('username')
  ensure
    holder&.kill
    loader&.kill
  end
end
