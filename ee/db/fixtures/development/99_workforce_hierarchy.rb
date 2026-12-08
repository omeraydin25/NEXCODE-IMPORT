# frozen_string_literal: true

# Seeds a tenant's workforce hierarchy (people, a tree of supervisory units and the
# memberships of people in them) so the read API can be exercised locally and query
# plans can be taken against a tenant the size of a real customer's.
#
#   FILTER=99_workforce_hierarchy bundle exec rake db:seed_fu
#   FILTER=99_workforce_hierarchy COUNT=50000 bundle exec rake db:seed_fu
#   FILTER=99_workforce_hierarchy COUNT=50000 GROUP_ID=22 bundle exec rake db:seed_fu

class Gitlab::Seeder::WorkforceHierarchy # rubocop:disable Style/ClassAndModuleChildren -- this is a seed script
  DEFAULT_COUNT = 10_000
  # CI runs every fixture, and the seed coverage report only needs a handful of rows.
  CI_COUNT = 100
  MAX_COUNT = 50_000
  # 50,000 people give the 10,000 units of the largest tenant we support.
  PEOPLE_PER_UNIT = 5
  BATCH_SIZE = 5_000
  MATCHED_SHARE = 0.7
  # The reasons the sync can report for each subject kind.
  DEFECT_REASONS = {
    person: %i[missing_identifier duplicate_identifier duplicate_email missing_name value_too_long],
    workforce_unit: %i[missing_identifier duplicate_identifier missing_name value_too_long parent_not_found
      parent_cycle manager_not_found],
    membership: %i[missing_unit unit_not_found]
  }.freeze
  # The rest have no unit, like a person whose supervisory organization is empty or unknown.
  MEMBER_SHARE = 0.95
  UNIT_TYPE = 'supervisory'
  # Children per unit: few at the top, more towards the front line. This gives
  # about 7 levels at 10,000 units.
  TOP_LEVELS = 2
  TOP_SPAN = (2..4)
  SPAN = (4..10)
  RANDOM_SEED = 629_837

  def self.default_count
    ENV['CI'] ? CI_COUNT : DEFAULT_COUNT
  end

  def initialize(group, count)
    @group = group
    @count = count.clamp(1, MAX_COUNT)
    @unit_count = (@count / PEOPLE_PER_UNIT).clamp(1, @count)
    @unit_ids = []
    @random = Random.new(RANDOM_SEED)
  end

  def seed!
    hierarchy = Workforce::Hierarchy.find_or_initialize_by(group: @group)
    hierarchy.update!(integration: integration)
    # Not a has_many delete_all: it nullifies the foreign key, which the NOT NULL column rejects.
    [Workforce::UnitMembership, Workforce::Person, Workforce::Unit].each do |model|
      model.in_hierarchy(hierarchy).delete_all
    end

    @user_ids = User.active.order(:id).limit((@count * MATCHED_SHARE).to_i).pluck(:id)

    (1..@count).each_slice(BATCH_SIZE) do |sequences|
      Workforce::Person.insert_all!(sequences.map { |sequence| person_row(hierarchy, sequence) })
    end

    seed_defects(hierarchy)
    unit_level = create_unit_level(hierarchy, [nil])
    unit_level = create_unit_level(hierarchy, unit_level) while @unit_ids.size < @unit_count && unit_level.any?

    membership_count = create_memberships(hierarchy)

    Gitlab::Seeder.log_message(
      "Seeded #{@count} people, #{@unit_ids.size} units and #{membership_count} memberships " \
        "into the workforce hierarchy of #{@group.full_path}."
    )
  end

  private

  # @note One defect of every reason for each subject kind the reason applies to, as the latest
  #   sync run would leave them.
  def seed_defects(hierarchy)
    Workforce::SyncDefect.delete_for_hierarchy(hierarchy)

    defects = DEFECT_REASONS.flat_map do |subject_kind, reasons|
      reasons.each_with_index.map { |reason, index| defect_row(subject_kind, reason, index + 1) }
    end

    Workforce::SyncDefect.insert_for_hierarchy(hierarchy, defects)
  end

  def defect_row(subject_kind, reason, row_number)
    {
      subject_kind: subject_kind,
      reason: reason,
      row_number: row_number,
      # A row without an identifier is located by its position in the report only.
      external_xid: reason == :missing_identifier ? nil : "wd-defect-#{subject_kind}-#{row_number}",
      # For a membership, the identifier of the workforce unit the person points to.
      related_xid: reason == :unit_not_found ? 'wd-unit-missing' : nil
    }
  end

  def span_of_control(parent)
    return 1 if parent.nil?

    @random.rand(parent[:traversal_ids].size <= TOP_LEVELS ? TOP_SPAN : SPAN)
  end

  # @note Each batch inserts its rows and appends each row's own id to the inherited path in one
  #   transaction, and levels go root to leaf, so every committed state is a valid tree.
  def create_unit_level(hierarchy, parents)
    unit_rows_for_level(hierarchy, parents).each_slice(BATCH_SIZE).flat_map do |slice|
      ids = Workforce::Unit.transaction do
        inserted = Workforce::Unit.insert_all!(slice, returning: %w[id]).rows.flatten
        Workforce::Unit.where(id: inserted).update_all('traversal_ids = traversal_ids || id')
        inserted
      end

      units = Workforce::Unit.where(id: ids)
      @unit_ids.concat(ids)

      units.order(:id).pluck(:external_xid, :traversal_ids).map do |xid, path|
        { external_xid: xid, traversal_ids: path }
      end
    end
  end

  def unit_rows_for_level(hierarchy, parents)
    rows = []

    parents.each do |parent|
      span_of_control(parent).times do
        return rows if @unit_ids.size + rows.size >= @unit_count

        rows << unit_row(hierarchy, parent, @unit_ids.size + rows.size + 1)
      end
    end

    rows
  end

  # @note People are dealt out to the units in turn, so a unit's manager is also one of its members.
  def create_memberships(hierarchy)
    person_ids = Workforce::Person.in_hierarchy(hierarchy).pluck(:external_xid, :id).to_h
    member_count = (@count * MEMBER_SHARE).ceil
    now = Time.current

    (1..member_count).each_slice(BATCH_SIZE) do |sequences|
      Workforce::UnitMembership.insert_all!(
        sequences.map do |sequence|
          {
            workforce_hierarchy_id: hierarchy.id,
            group_id: hierarchy.group_id,
            workforce_person_id: person_ids.fetch("wd-#{sequence}"),
            workforce_unit_id: @unit_ids[(sequence - 1) % @unit_ids.size],
            unit_type: UNIT_TYPE,
            created_at: now,
            updated_at: now
          }
        end
      )
    end

    member_count
  end

  def unit_row(hierarchy, parent, sequence)
    now = Time.current

    {
      workforce_hierarchy_id: hierarchy.id,
      group_id: hierarchy.group_id,
      traversal_ids: parent ? parent[:traversal_ids] : [],
      external_xid: "org-#{sequence}",
      parent_external_xid: parent&.fetch(:external_xid),
      # There are fewer units than people, so every unit gets a manager who exists.
      manager_external_xid: "wd-#{sequence}",
      unit_type: UNIT_TYPE,
      name: "Seed Unit #{sequence}",
      created_at: now,
      updated_at: now
    }
  end

  # @note Inactive, so no sync ever runs against a seeded hierarchy and no connection details are needed.
  def integration
    Integrations::Workday.find_or_create_by!(group: @group) do |integration|
      integration.active = false
    end
  end

  def person_row(hierarchy, sequence)
    now = Time.current

    {
      workforce_hierarchy_id: hierarchy.id,
      # insert_all bypasses populate_sharding_key, so the sharding key is set here.
      group_id: hierarchy.group_id,
      user_id: @user_ids.pop,
      external_xid: "wd-#{sequence}",
      created_at: now,
      updated_at: now
    }
  end
end

Gitlab::Seeder.quiet do
  # The tenant on GitLab.com is a root group.
  group = ENV['GROUP_ID'] ? Group.find(ENV['GROUP_ID']) : Group.top_level.first

  if group.nil?
    puts 'Skipped: no group to attach a workforce hierarchy to.'
  else
    # Workforce::Hierarchy rejects a subgroup, so a subgroup GROUP_ID fails on create.
    count = ENV.fetch('COUNT', Gitlab::Seeder::WorkforceHierarchy.default_count).to_i

    Gitlab::Seeder::WorkforceHierarchy.new(group, count).seed!
  end
end
