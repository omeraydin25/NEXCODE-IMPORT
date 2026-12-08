# frozen_string_literal: true

require 'fast_spec_helper'
require 'rspec-parameterized'

RSpec.describe Gitlab::Database::PgAsh::PsqlScript, feature_category: :database do
  describe '.to_sql' do
    subject(:to_sql) { described_class.to_sql(script) }

    context 'with the psql settings of pg_ash 2.0-beta1' do
      let(:script) do
        <<~SQL
          \\set ON_ERROR_ROLLBACK off
          \\set ON_ERROR_STOP on
          begin;
          select '\\not a psql command';
          commit;
        SQL
      end

      it 'drops the settings' do
        expect(to_sql).to eq(<<~SQL)
          begin;
          select '\\not a psql command';
          commit;
        SQL
      end
    end

    context 'with the include-mode blocks of pg_ash 2.0-rc3' do
      let(:script) do
        <<~SQL
          \\set ON_ERROR_STOP on
          select 'false' as pg_ash_install_in_migration_transaction
          \\gset
          \\if :pg_ash_install_in_migration_transaction
          \\else
          begin;
          \\endif
          create schema if not exists ash;
          \\if :pg_ash_install_in_migration_transaction
          \\else
          commit;
          \\endif
          \\unset pg_ash_install_in_migration_transaction
        SQL
      end

      it 'ends the query before the blocks and keeps their else branches' do
        expect(to_sql).to eq(<<~SQL)
          select 'false' as pg_ash_install_in_migration_transaction
          ;
          begin;
          create schema if not exists ash;
          commit;
        SQL
      end
    end

    context 'with a psql command that is not accepted' do
      where(:case_name, :script) do
        [
          ['a statement in the include-mode branch',
            "\\if :pg_ash_install_in_migration_transaction\nsavepoint ash;\n\\else\nbegin;\n\\endif\n"],
          ['a trailing space after the include-mode condition',
            "\\if :pg_ash_install_in_migration_transaction \n\\else\nbegin;\n\\endif\n"],
          ['an indented command', "select 1;\n  \\ir other.sql\n"],
          ['an else without an if', "select 1;\n\\else\nselect 2;\n"],
          ['a gset outside the include-mode block', "select 1 as one\n\\gset\n"],
          ['another psql setting', "\\set ECHO all\nselect 1;\n"],
          ['an accepted line repeated in a function body',
            "\\set ON_ERROR_STOP on\nselect $body$\n\\set ON_ERROR_STOP on\n$body$;\n"]
        ]
      end

      with_them do
        it 'raises' do
          expect { to_sql }.to raise_error(described_class::UnsupportedCommandError, /psql command GitLab .+: \\/)
        end
      end
    end
  end
end
