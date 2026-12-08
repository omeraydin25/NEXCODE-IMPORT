# frozen_string_literal: true

require 'rubocop_spec_helper'
require_relative '../../../../rubocop/cop/migration/click_house_alter_during_mutation'

RSpec.describe RuboCop::Cop::Migration::ClickHouseAlterDuringMutation, feature_category: :database do
  def msg(line)
    "This `ALTER` can run while the background mutation started on line #{line} is unfinished. " \
      'Make the mutation the last statement in the method, or use `execute_when_idle` for every `ALTER` ' \
      'in the method. See https://docs.gitlab.com/development/database/clickhouse/clickhouse_within_gitlab/' \
      '#order-alter-statements-around-background-mutations'
  end

  before do
    allow(cop).to receive_messages(in_click_house_migration?: true, time_enforced?: true)
  end

  describe 'statement order' do
    it 'registers offenses and corrects an ADD COLUMN after DROP PROJECTION with mutations_sync = 0' do
      expect_offense(<<~RUBY)
        class AddColumn < ClickHouse::Migration
          def up
            execute <<~SQL
            ^^^^^^^ #{msg(3)}
              ALTER TABLE t DROP PROJECTION IF EXISTS p SETTINGS mutations_sync = 0
            SQL

            execute <<~SQL
            ^^^^^^^ #{msg(3)}
              ALTER TABLE t ADD COLUMN IF NOT EXISTS c UInt8
            SQL
          end
        end
      RUBY

      expect_correction(<<~RUBY)
        class AddColumn < ClickHouse::Migration
          def up
            execute_when_idle <<~SQL
              ALTER TABLE t DROP PROJECTION IF EXISTS p SETTINGS mutations_sync = 0
            SQL

            execute_when_idle <<~SQL
              ALTER TABLE t ADD COLUMN IF NOT EXISTS c UInt8
            SQL
          end
        end
      RUBY
    end

    it 'registers offenses on ALTERs before the mutation, which a retry reruns' do
      expect_offense(<<~RUBY)
        class AddColumnAndProjection < ClickHouse::Migration
          def up
            execute 'ALTER TABLE t ADD COLUMN IF NOT EXISTS c UInt8'
            ^^^^^^^ #{msg(4)}
            execute 'ALTER TABLE t DROP PROJECTION IF EXISTS p'
            ^^^^^^^ #{msg(4)}
            execute 'ALTER TABLE t ADD PROJECTION IF NOT EXISTS q (SELECT * ORDER BY id)'
            ^^^^^^^ #{msg(4)}
          end
        end
      RUBY
    end

    it 'registers offenses on every ALTER in the method, including ones on other tables' do
      expect_offense(<<~RUBY)
        class TwoTables < ClickHouse::Migration
          def up
            execute 'ALTER TABLE t ADD PROJECTION IF NOT EXISTS p (SELECT * ORDER BY id)'
            ^^^^^^^ #{msg(4)}
            execute 'ALTER TABLE t MATERIALIZE PROJECTION p SETTINGS mutations_sync = 0'
            ^^^^^^^ #{msg(4)}
            execute 'ALTER TABLE u ADD COLUMN IF NOT EXISTS c UInt8'
            ^^^^^^^ #{msg(4)}
          end
        end
      RUBY
    end

    it 'registers an offense when a statement that is not an ALTER follows the mutation' do
      expect_offense(<<~RUBY)
        class Backfill < ClickHouse::Migration
          SQL = 'SELECT 1'

          def up
            execute 'ALTER TABLE t MATERIALIZE COLUMN c'
            ^^^^^^^ #{msg(5)}
            execute 'INSERT INTO u SELECT number FROM numbers(10)'
            execute SQL
          end
        end
      RUBY
    end

    it 'registers offenses when a mutation follows another mutation' do
      expect_offense(<<~RUBY)
        class TwoMutations < ClickHouse::Migration
          def up
            execute 'ALTER TABLE t MATERIALIZE COLUMN c SETTINGS mutations_sync = 0'
            ^^^^^^^ #{msg(3)}
            execute 'ALTER TABLE t MATERIALIZE INDEX i SETTINGS mutations_sync = 0'
            ^^^^^^^ #{msg(3)}
          end
        end
      RUBY
    end

    it 'registers an offense only on the plain execute call' do
      expect_offense(<<~RUBY)
        class Mixed < ClickHouse::Migration
          def up
            execute_when_idle 'ALTER TABLE t MATERIALIZE PROJECTION p'
            execute 'ALTER TABLE u ADD COLUMN IF NOT EXISTS c UInt8'
            ^^^^^^^ #{msg(3)}
          end
        end
      RUBY

      expect_correction(<<~RUBY)
        class Mixed < ClickHouse::Migration
          def up
            execute_when_idle 'ALTER TABLE t MATERIALIZE PROJECTION p'
            execute_when_idle 'ALTER TABLE u ADD COLUMN IF NOT EXISTS c UInt8'
          end
        end
      RUBY
    end

    it 'matches parenthesized calls, double-quoted strings, squished heredocs, and any table name' do
      expect_offense(<<~'RUBY', msg: msg(3))
        class Parens < ClickHouse::Migration
          def up
            execute("ALTER TABLE `db`.`T` ON CLUSTER c MATERIALIZE INDEX i")
            ^^^^^^^ %{msg}
            execute <<~SQL.squish
            ^^^^^^^ %{msg}
              ALTER TABLE #{table_name} ADD COLUMN IF NOT EXISTS c UInt8
            SQL
          end
        end
      RUBY
    end

    it 'registers no offense when the mutation is the last statement' do
      expect_no_offenses(<<~RUBY)
        class AddProjection < ClickHouse::Migration
          def up
            execute 'CREATE TABLE IF NOT EXISTS u (id UInt8) ENGINE = MergeTree ORDER BY id'
            execute 'ALTER TABLE u ADD COLUMN IF NOT EXISTS c UInt8'
            execute 'ALTER TABLE t ADD PROJECTION IF NOT EXISTS p (SELECT * ORDER BY id)'
            execute 'ALTER TABLE t MATERIALIZE PROJECTION p'
          end
        end
      RUBY
    end

    it 'registers no offense when every ALTER uses execute_when_idle' do
      expect_no_offenses(<<~RUBY)
        class Guarded < ClickHouse::Migration
          def up
            execute_when_idle 'ALTER TABLE t DROP PROJECTION IF EXISTS p SETTINGS mutations_sync = 0'
            execute_when_idle 'ALTER TABLE t ADD COLUMN IF NOT EXISTS c UInt8'
            execute_when_idle 'ALTER TABLE u ADD COLUMN IF NOT EXISTS c UInt8'
            execute 'INSERT INTO u SELECT number FROM numbers(10)'
          end
        end
      RUBY
    end

    it 'checks up and down separately' do
      expect_no_offenses(<<~RUBY)
        class UpAndDown < ClickHouse::Migration
          def up
            execute 'ALTER TABLE t MATERIALIZE PROJECTION p'
          end

          def down
            execute 'ALTER TABLE t DROP COLUMN IF EXISTS c'
          end
        end
      RUBY
    end

    it 'registers offenses in down' do
      expect_offense(<<~RUBY)
        class Rollback < ClickHouse::Migration
          def down
            execute 'ALTER TABLE t DROP INDEX IF EXISTS i'
            ^^^^^^^ #{msg(3)}
            execute 'ALTER TABLE t DROP COLUMN IF EXISTS c'
            ^^^^^^^ #{msg(3)}
          end
        end
      RUBY
    end

    it 'does not inline up into down' do
      expect_no_offenses(<<~RUBY)
        class Rollback < ClickHouse::Migration
          def up
            execute 'ALTER TABLE t MATERIALIZE PROJECTION p'
          end

          def down
            up
            execute 'ALTER TABLE t DROP COLUMN IF EXISTS c'
          end
        end
      RUBY
    end
  end

  describe 'statements that start a mutation' do
    where(:command) do
      [
        'MATERIALIZE INDEX i',
        'MATERIALIZE PROJECTION p',
        'MATERIALIZE COLUMN c',
        'MATERIALIZE TTL',
        'MATERIALIZE STATISTICS c',
        'DROP PROJECTION IF EXISTS p',
        'CLEAR PROJECTION p',
        'DROP INDEX IF EXISTS i',
        'DROP STATISTICS c',
        'CLEAR COLUMN c',
        'CLEAR INDEX i',
        'CLEAR STATISTICS c',
        'RENAME COLUMN a TO b',
        'APPLY DELETED MASK',
        'APPLY PATCHES',
        'DELETE WHERE id = 1',
        'ON CLUSTER c DELETE WHERE id = 1',
        'UPDATE c = 1 WHERE id = 1',
        'ADD COLUMN IF NOT EXISTS d UInt8, UPDATE d = 1 WHERE 1',
        'MODIFY TTL toDateTime(ts) + INTERVAL 1 MONTH',
        'MODIFY COLUMN c UInt8 TTL toDateTime(ts) + INTERVAL 1 DAY',
        'MATERIALIZE PROJECTION p SETTINGS mutations_sync = 2'
      ]
    end

    with_them do
      it 'makes a following ALTER an offense' do
        expect_offense(<<~RUBY)
          class Mutation < ClickHouse::Migration
            def up
              execute 'ALTER TABLE t #{command}'
              ^^^^^^^ #{msg(3)}
              execute 'ALTER TABLE t ADD COLUMN IF NOT EXISTS e UInt8'
              ^^^^^^^ #{msg(3)}
            end
          end
        RUBY
      end
    end
  end

  describe 'statements that do not start a mutation' do
    where(:command) do
      [
        'ADD COLUMN IF NOT EXISTS d UInt8',
        'ADD COLUMN IF NOT EXISTS updated_at DateTime',
        'ADD INDEX IF NOT EXISTS i c TYPE minmax GRANULARITY 1',
        'ADD PROJECTION IF NOT EXISTS p (SELECT * ORDER BY id)',
        'MODIFY SETTING index_granularity = 8192',
        "MODIFY COMMENT 'events'",
        'ADD COLUMN IF NOT EXISTS d UInt8 SETTINGS mutations_sync = 0',
        "MODIFY COLUMN c String COMMENT 'ttl in days'",
        "MODIFY COMMENT 'events, delete old rows'",
        'MODIFY TTL toDateTime(ts) + INTERVAL 1 MONTH SETTINGS materialize_ttl_after_modify = 0',
        'ADD COLUMN IF NOT EXISTS d UInt8 -- MATERIALIZE PROJECTION p later',
        '/* MATERIALIZE PROJECTION p */ ADD COLUMN IF NOT EXISTS d UInt8',
        'DROP COLUMN IF EXISTS d'
      ]
    end

    with_them do
      it 'registers no offense on the following ALTER' do
        expect_no_offenses(<<~RUBY)
          class NoMutation < ClickHouse::Migration
            def up
              execute <<~SQL
                ALTER TABLE t #{command}
              SQL
              execute 'ALTER TABLE t ADD COLUMN IF NOT EXISTS e UInt8'
            end
          end
        RUBY
      end
    end
  end

  describe 'helper methods' do
    it 'registers offenses and corrects a heredoc in a helper that is called twice' do
      expect_offense(<<~'RUBY', msg: msg(13))
        class TwoProjections < ClickHouse::Migration
          def up
            add_projection('a')
            add_projection('b')
          end

          private

          def add_projection(name)
            execute <<~SQL
            ^^^^^^^ %{msg}
              ALTER TABLE t ADD PROJECTION IF NOT EXISTS #{name} (SELECT * ORDER BY id)
            SQL
            execute "ALTER TABLE t MATERIALIZE PROJECTION #{name}"
            ^^^^^^^ %{msg}
          end
        end
      RUBY

      expect_correction(<<~'RUBY')
        class TwoProjections < ClickHouse::Migration
          def up
            add_projection('a')
            add_projection('b')
          end

          private

          def add_projection(name)
            execute_when_idle <<~SQL
              ALTER TABLE t ADD PROJECTION IF NOT EXISTS #{name} (SELECT * ORDER BY id)
            SQL
            execute_when_idle "ALTER TABLE t MATERIALIZE PROJECTION #{name}"
          end
        end
      RUBY
    end

    it 'registers no offense for a helper that is called once with its mutation last' do
      expect_no_offenses(<<~'RUBY')
        class OneProjection < ClickHouse::Migration
          def up
            add_projection('a')
          end

          private

          def add_projection(name)
            execute "ALTER TABLE t ADD PROJECTION IF NOT EXISTS #{name} (SELECT * ORDER BY id)"
            execute "ALTER TABLE t MATERIALIZE PROJECTION #{name}"
          end
        end
      RUBY
    end

    it 'registers offenses when an ALTER in up follows a mutation in a helper' do
      expect_offense(<<~'RUBY', msg: msg(10))
        class HelperMutation < ClickHouse::Migration
          def up
            materialize(table: 'events')
            execute 'ALTER TABLE events ADD COLUMN IF NOT EXISTS d UInt8'
            ^^^^^^^ %{msg}
          end

          private

          def materialize(table:)
            execute "ALTER TABLE #{table} MATERIALIZE PROJECTION p"
            ^^^^^^^ %{msg}
          end
        end
      RUBY
    end

    it 'follows helpers up to five levels deep' do
      expect_offense(<<~RUBY)
        class NestedHelpers < ClickHouse::Migration
          def up
            h1
            execute 'ALTER TABLE t ADD COLUMN IF NOT EXISTS c UInt8'
            ^^^^^^^ #{msg(26)}
          end

          private

          def h1
            h2
          end

          def h2
            h3
          end

          def h3
            h4
          end

          def h4
            h5
          end

          def h5
            execute 'ALTER TABLE t MATERIALIZE PROJECTION p'
            ^^^^^^^ #{msg(26)}
          end
        end
      RUBY
    end

    it 'stops following helpers after five levels' do
      expect_no_offenses(<<~RUBY)
        class DeepHelpers < ClickHouse::Migration
          def up
            h1
            execute 'ALTER TABLE t ADD COLUMN IF NOT EXISTS c UInt8'
          end

          private

          def h1
            h2
          end

          def h2
            h3
          end

          def h3
            h4
          end

          def h4
            h5
          end

          def h5
            h6
          end

          def h6
            execute 'ALTER TABLE t MATERIALIZE PROJECTION p'
          end
        end
      RUBY
    end

    it 'stops expanding recursive helpers' do
      expect_no_offenses(<<~RUBY)
        class Recursive < ClickHouse::Migration
          def up
            first
          end

          private

          def first
            second
          end

          def second
            first
          end
        end
      RUBY
    end
  end

  describe 'loops' do
    it 'registers offenses and corrects a loop whose later pass follows a mutation' do
      expect_offense(<<~'RUBY', msg: msg(5))
        class ProjectionLoop < ClickHouse::Migration
          def up
            %w[a b].each do |name|
              execute "ALTER TABLE t ADD PROJECTION IF NOT EXISTS #{name} (SELECT * ORDER BY id)"
              ^^^^^^^ %{msg}
              execute "ALTER TABLE t MATERIALIZE PROJECTION #{name}"
              ^^^^^^^ %{msg}
            end
          end
        end
      RUBY

      expect_correction(<<~'RUBY')
        class ProjectionLoop < ClickHouse::Migration
          def up
            %w[a b].each do |name|
              execute_when_idle "ALTER TABLE t ADD PROJECTION IF NOT EXISTS #{name} (SELECT * ORDER BY id)"
              execute_when_idle "ALTER TABLE t MATERIALIZE PROJECTION #{name}"
            end
          end
        end
      RUBY
    end

    where(:loop_start) do
      [
        'TABLES.each do |table|',
        'TABLES.each do',
        'TABLES.reverse_each do |table|',
        'TABLES.each.with_index do |table, _index|',
        'TABLES.each_slice(1) do |table|',
        'for table in TABLES',
        'for table, _column in TABLES',
        'while more?'
      ]
    end

    with_them do
      it 'reads the loop body twice, because a later pass runs after an earlier mutation' do
        expect_offense(<<~RUBY, msg: msg(7))
          class PerTableLoop < ClickHouse::Migration
            TABLES = %w[a b].freeze

            def up
              #{loop_start}
                execute "ALTER TABLE \#{table} ADD COLUMN IF NOT EXISTS c UInt8"
                ^^^^^^^ %{msg}
                execute "ALTER TABLE \#{table} MATERIALIZE COLUMN c"
                ^^^^^^^ %{msg}
              end
            end
          end
        RUBY
      end
    end

    where(:wrapper) do
      ['with_retries do', 'timestamps do']
    end

    with_them do
      it 'reads the body of a block that is not an iterator once' do
        expect_no_offenses(<<~RUBY)
          class Wrapper < ClickHouse::Migration
            def up
              #{wrapper}
                execute 'ALTER TABLE t ADD PROJECTION IF NOT EXISTS p (SELECT * ORDER BY id)'
                execute 'ALTER TABLE t MATERIALIZE PROJECTION p'
              end
            end
          end
        RUBY
      end
    end
  end

  describe 'method definitions' do
    it 'checks def self.up' do
      expect_offense(<<~RUBY)
        class ClassMethods < ClickHouse::Migration
          def self.up
            execute 'ALTER TABLE t MATERIALIZE PROJECTION p'
            ^^^^^^^ #{msg(3)}
            execute 'ALTER TABLE t ADD COLUMN IF NOT EXISTS c UInt8'
            ^^^^^^^ #{msg(3)}
          end
        end
      RUBY
    end

    it 'prefers the instance up over a class method with the same name' do
      expect_offense(<<~RUBY)
        class BothUps < ClickHouse::Migration
          def up
            execute 'ALTER TABLE t MATERIALIZE PROJECTION p'
            ^^^^^^^ #{msg(3)}
            execute 'ALTER TABLE t ADD COLUMN IF NOT EXISTS c UInt8'
            ^^^^^^^ #{msg(3)}
          end

          def self.up
            execute 'SELECT 1'
          end
        end
      RUBY
    end

    it 'does not let a nested class replace the migration up' do
      expect_offense(<<~RUBY)
        class Outer < ClickHouse::Migration
          def up
            execute 'ALTER TABLE t MATERIALIZE PROJECTION p'
            ^^^^^^^ #{msg(3)}
            execute 'ALTER TABLE t ADD COLUMN IF NOT EXISTS c UInt8'
            ^^^^^^^ #{msg(3)}
          end

          class Inner
            def up; end
          end
        end
      RUBY
    end
  end

  describe 'path scoping and EnforcedSince' do
    let(:cop_config) { { 'EnforcedSince' => 20260614071603 } }
    let(:source) do
      <<~RUBY
        class AddColumn < ClickHouse::Migration
          def up
            execute 'ALTER TABLE t MATERIALIZE PROJECTION p'
            execute 'ALTER TABLE t ADD COLUMN IF NOT EXISTS c UInt8'
          end
        end
      RUBY
    end

    before do
      allow(cop).to receive(:in_click_house_migration?).and_call_original
      allow(cop).to receive(:time_enforced?).and_call_original
    end

    %w[
      db/click_house/migrate/main/20260614071604_add_column.rb
      db/click_house/post_migrate/main/20260614071604_add_column.rb
    ].each do |path|
      it "registers offenses in #{path}" do
        expect_offense(<<~RUBY, path)
          class AddColumn < ClickHouse::Migration
            def up
              execute 'ALTER TABLE t MATERIALIZE PROJECTION p'
              ^^^^^^^ #{msg(3)}
              execute 'ALTER TABLE t ADD COLUMN IF NOT EXISTS c UInt8'
              ^^^^^^^ #{msg(3)}
            end
          end
        RUBY
      end
    end

    %w[
      db/click_house/migrate/main/20260614071603_add_column.rb
      db/migrate/20260614071604_add_column.rb
      app/models/add_column.rb
    ].each do |path|
      it "registers no offense in #{path}" do
        expect_no_offenses(source, path)
      end
    end
  end
end
