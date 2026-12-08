# frozen_string_literal: true

require 'fast_spec_helper'

RSpec.describe Gitlab::Database::PostgresqlAdapter::DumpSchemaVersionsMixin, feature_category: :database do
  # Rails 8.0 calls dump_schema_information, Rails 8.1 calls dump_schema_versions
  where(:method_name) do
    %i[dump_schema_versions dump_schema_information]
  end

  with_them do
    let(:instance_class) do
      klass = Class.new do
        def original_dump; end
      end

      klass.define_method(method_name) { original_dump }
      klass.prepend(described_class)

      klass
    end

    let(:instance) { instance_class.new }

    it 'calls SchemaMigrations touch_all and skips original implementation' do
      expect(Gitlab::Database::SchemaMigrations).to receive(:touch_all).with(instance)
      expect(instance).not_to receive(:original_dump)

      expect(instance.public_send(method_name)).to be_nil
    end

    it 'does not call touch_all in production' do
      allow(Rails).to receive(:env).and_return(ActiveSupport::StringInquirer.new('production'))

      expect(Gitlab::Database::SchemaMigrations).not_to receive(:touch_all)
      expect(instance).not_to receive(:original_dump)

      instance.public_send(method_name)
    end
  end
end
