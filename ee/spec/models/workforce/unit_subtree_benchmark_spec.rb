# frozen_string_literal: true

require 'spec_helper'
require 'benchmark'

# Skipped unless BENCHMARK is set: a wall-clock assertion on a shared runner would be flaky.
# Sized like the largest tenant we support. Run by:
#   BENCHMARK=1 bundle exec rspec ee/spec/models/workforce/unit_subtree_benchmark_spec.rb
RSpec.describe Workforce::Unit, 'subtree benchmark', if: ENV.key?('BENCHMARK'),
  feature_category: :value_stream_management do
  let(:unit_count) { ENV.fetch('UNITS', 10_000).to_i }
  let(:people_count) { ENV.fetch('COUNT', 50_000).to_i }
  let(:branching) { 7 }
  let(:budget_ms) { 100 }

  # One unit per level, so the measurement covers the whole-org read at the root as
  # well as the narrower reads further down that most dashboard filters will issue.
  it 'resolves any unit subtree and its people within the budget' do
    hierarchy = create(:workforce_hierarchy)
    spine = build_tree(hierarchy, unit_count, branching)
    add_people(hierarchy, people_count)
    %w[workforce_units workforce_people workforce_unit_memberships].each do |table|
      ApplicationRecord.connection.execute("ANALYZE #{table}")
    end

    expect(described_class.in_hierarchy(hierarchy).count).to eq(unit_count)
    expect(Workforce::UnitMembership.in_hierarchy(hierarchy).count).to eq(people_count)

    spine.each_with_index do |unit, depth|
      units = described_class.subtree_of(unit).count
      people = Workforce::Person.in_unit_subtree(unit).count
      units_ms = Benchmark.realtime { described_class.subtree_of(unit).pluck(:id) } * 1000
      people_ms = Benchmark.realtime { Workforce::Person.in_unit_subtree(unit).pluck(:id) } * 1000

      puts format(
        'depth %<depth>d: %<units>6d units in %<units_ms>6.1f ms, %<people>6d people in %<people_ms>6.1f ms',
        depth: depth, units: units, units_ms: units_ms, people: people, people_ms: people_ms
      )

      expect(units_ms).to be < budget_ms
      expect(people_ms).to be < budget_ms

      # For a subtree holding a large share of the units, a sequential scan is the cheaper plan.
      next if units > unit_count / 10

      expect(query_plan(described_class.subtree_of(unit)))
        .to include('index_workforce_units_on_hierarchy_id_and_traversal_ids')
    end
  end

  def query_plan(relation)
    ApplicationRecord.connection.select_rows("EXPLAIN #{relation.to_sql}").flatten.join("\n")
  end

  def tenant_columns(hierarchy)
    {
      workforce_hierarchy_id: hierarchy.id, group_id: hierarchy.group_id,
      created_at: Time.current, updated_at: Time.current
    }
  end

  # @note Same write pattern as ee/db/fixtures/development/99_workforce_hierarchy.rb, with a
  #   fixed number of children: insert a level, then append each row's own id to its parent's path.
  # @return [Array<Workforce::Unit>] the leftmost unit of each level, root first
  def build_tree(hierarchy, count, branching)
    created = 0
    spine = []
    parents = [nil]
    fanout = 1

    # Not parents.any?: the root level's parent is nil, and [nil].any? is false.
    while created < count && parents.present?
      rows = parents.flat_map { |parent| [parent] * fanout }.first(count - created).map.with_index(1) do |parent, i|
        tenant_columns(hierarchy).merge(
          traversal_ids: parent ? parent[:traversal_ids] : [],
          external_xid: "org-#{created + i}",
          parent_external_xid: parent && parent[:external_xid],
          unit_type: 'supervisory',
          name: "Unit #{created + i}"
        )
      end

      ids = rows.each_slice(5_000).flat_map do |slice|
        described_class.insert_all!(slice, returning: %w[id]).rows.flatten
      end

      described_class.where(id: ids).update_all('traversal_ids = traversal_ids || id')
      created += ids.size
      fanout = branching

      parents = described_class.where(id: ids).order(:id).pluck(:external_xid, :traversal_ids).map do |xid, path|
        { external_xid: xid, traversal_ids: path }
      end

      spine << described_class.find_by(
        workforce_hierarchy_id: hierarchy.id, external_xid: parents.first[:external_xid]
      )
    end

    spine
  end

  # @note Deals the people out to the units in turn, one membership each.
  def add_people(hierarchy, count)
    unit_ids = described_class.in_hierarchy(hierarchy).order(:id).pluck(:id)

    (1..count).each_slice(5_000) do |sequences|
      person_ids = Workforce::Person.insert_all!(
        sequences.map do |sequence|
          tenant_columns(hierarchy).merge(external_xid: "wd-#{sequence}")
        end,
        returning: %w[id]
      ).rows.flatten

      Workforce::UnitMembership.insert_all!(
        sequences.zip(person_ids).map do |sequence, person_id|
          tenant_columns(hierarchy).merge(
            workforce_person_id: person_id, workforce_unit_id: unit_ids[sequence % unit_ids.size],
            unit_type: 'supervisory'
          )
        end
      )
    end
  end
end
