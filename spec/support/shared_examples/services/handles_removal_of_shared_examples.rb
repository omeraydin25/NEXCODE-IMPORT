# frozen_string_literal: true

# As each `by:` method returns, and as Rails sends the parent's own DELETE for `by: :dependent`, the
# parent still exists, so the cascade can't have removed the rows yet.
# See doc/development/database/foreign_keys.md#cascading-deletes for the values a spec defines.
RSpec.shared_examples 'a service that removes its handles_removal_of rows' do
  let(:removal_execute_args) { [] }

  # @note Override when a later step, such as a worker, deletes the parent row.
  def finish_removal; end

  it 'removes the rows of each handles_removal_of declaration before deleting the parent', :aggregate_failures do
    handlers = removal_service.class.own_removal_handlers
    columns = handlers.keys.index_with { |table| foreign_key_columns(removal_parent, table) }
    dependent_tables = handlers.filter_map { |table, by| table if by == :dependent }
    tables_by_method = handlers.except(*dependent_tables)
      .group_by(&:last).transform_values { |pairs| pairs.map(&:first) }

    handlers.each_key do |table|
      expect(rows_pointing_at(removal_parent, table, columns[table])).to be_positive,
        "the setup creates no #{table} row"
    end

    called = Set.new
    tables_by_method.each do |method, tables|
      allow(removal_service).to receive(method).and_wrap_original do |original, *args, **kwargs, &block|
        original.call(*args, **kwargs, &block).tap do
          called << method

          expect(removal_parent.class.unscoped.exists?(removal_parent.id)).to be(true),
            "#{method} ran after the parent was deleted"
          tables.each do |table|
            expect(rows_pointing_at(removal_parent, table, columns[table])).to eq(0), "#{method} left #{table} rows"
          end
        end
      end
    end

    tables_left = tables_left_when_parent_deleted(dependent_tables, columns) do
      removal_service.execute(*removal_execute_args)
      finish_removal
    end

    expect(called).to match_array(tables_by_method.keys)
    next if dependent_tables.empty?

    expect(tables_left).not_to be_nil, "the parent row was never deleted"
    expect(tables_left).to be_empty, "#{tables_left&.join(', ')} rows still pointed at the parent as it was deleted"
  end

  # @note A notification's `start` runs before its statement does, so the parent row still exists here.
  def tables_left_when_parent_deleted(tables, columns, &block)
    parent = removal_parent
    parent_delete = /\ADELETE FROM #{Regexp.escape(parent.class.connection.quote_table_name(parent.class.table_name))} /
    count_rows = method(:rows_pointing_at)
    tables_left = nil
    listener = Object.new
    listener.define_singleton_method(:finish) { |*| nil }
    listener.define_singleton_method(:start) do |_name, _id, payload|
      next unless tables_left.nil? && payload[:sql].match?(parent_delete)

      tables_left = tables.select { |table| count_rows.call(parent, table, columns[table]).positive? }
    end

    ActiveSupport::Notifications.subscribed(listener, 'sql.active_record', &block)

    tables_left
  end

  # @note The parent and the table share a foreign key, so both live in the parent model's database.
  def foreign_key_columns(parent, table)
    Gitlab::Database::SharedModel.using_connection(parent.class.connection) do
      Gitlab::Database::PostgresForeignKey
        .by_constrained_table_name(table)
        .by_referenced_table_name(parent.class.table_name)
        .flat_map(&:constrained_columns)
    end
  end

  def rows_pointing_at(parent, table, columns)
    connection = parent.class.connection

    columns.sum do |column|
      connection.select_value(<<~SQL).to_i
        SELECT COUNT(*) FROM #{connection.quote_table_name(table)}
        WHERE #{connection.quote_column_name(column)} = #{Integer(parent.id)}
      SQL
    end
  end
end
