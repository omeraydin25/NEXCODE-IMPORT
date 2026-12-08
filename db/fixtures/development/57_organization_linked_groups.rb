# frozen_string_literal: true

# Seeds organization_linked_groups, which is empty in the upgrade stop dump, so migrations
# touching it are exercised by db:migrate:multi-version-upgrade.
class Gitlab::Seeder::OrganizationLinkedGroups # rubocop:disable Style/ClassAndModuleChildren -- seeder convention
  ORGANIZATION_PATH = 'linking-organization'
  GROUP_PATH = 'seeded-linked-group'

  def seed!
    # Only the cell whose sequence range covers DEFAULT_ORGANIZATION_ID has a default organization.
    default_organization = Organizations::Organization.default_organization
    unless default_organization
      warn "\nSkipping organization linked group seeds: this cell has no default organization"
      return
    end

    organization = find_or_create_organization
    return unless organization
    return if Organizations::LinkedGroup.exists?(organization_id: organization.id)

    Organizations::LinkedGroup.create!(organization: organization, group: seed_group(default_organization))
    print '.'
  end

  private

  # A linked group belongs to a non-default organization, so the seed creates one.
  def find_or_create_organization
    organization = Organizations::Organization.find_by(path: ORGANIZATION_PATH)
    return organization if organization

    candidate = Organizations::Organization.new(path: ORGANIZATION_PATH, name: 'Linking Organization')
    return candidate if candidate.save

    # A self-managed instance outside dev and test keeps only the default organization, and that
    # is the one refusal worth skipping. Any other is a fault and stops the seed.
    single_organization_only = candidate.errors.added?(
      :base, s_('Organization|Only one organization is allowed on this instance.'))
    raise ActiveRecord::RecordInvalid, candidate unless single_organization_only

    warn "\nSkipping organization linked group seeds: #{candidate.errors.full_messages.to_sentence}"
  end

  # A linked group is a top-level group from the default organization.
  def seed_group(default_organization)
    Group.find_by_full_path(GROUP_PATH) ||
      Group.create!(name: 'Seeded linked group', path: GROUP_PATH,
        visibility_level: Gitlab::VisibilityLevel::PRIVATE,
        organization: default_organization)
  end
end

Gitlab::Seeder.quiet do
  puts "\nGenerating organization linked group data"

  Gitlab::Seeder::OrganizationLinkedGroups.new.seed!
end
