# frozen_string_literal: true

require 'fast_spec_helper'

RSpec.describe Gitlab::Database::PgAsh, feature_category: :database do
  describe '.install_sql' do
    it 'converts every backslash line of the vendored script and keeps its one transaction', :aggregate_failures do
      sql = described_class.install_sql

      expect(sql).not_to match(/^\s*\\/)
      expect(sql.lines.count("begin;\n")).to eq(1)
      expect(sql.lines.count("commit;\n")).to eq(1)
    end
  end

  describe '.execute' do
    let(:connection) { double(:connection) } # rubocop:disable RSpec/VerifiedDoubles -- fast_spec_helper does not load the adapter

    it 'runs the statement with every analyzer that rejects unknown schemas suppressed' do
      analyzers = [
        Gitlab::Database::QueryAnalyzers::RestrictAllowedSchemas,
        Gitlab::Database::QueryAnalyzers::GitlabSchemasValidateConnection,
        Gitlab::Database::QueryAnalyzers::PreventCrossDatabaseModification,
        Gitlab::Database::QueryAnalyzers::GitlabSchemasMetrics
      ]
      allow(connection).to receive(:execute).with('SELECT 1') { analyzers.map(&:suppressed?) }

      expect(described_class.execute(connection, 'SELECT 1')).to all(be(true))
    end
  end
end
