# frozen_string_literal: true

require './spec/support/sidekiq_middleware'
require './lib/gitlab/faker/internet'

# rubocop:disable Rails/Output -- seed progress is reported on stdout
class Gitlab::Seeder::IsolatedOrganization # rubocop:disable Style/ClassAndModuleChildren -- seeder convention
  ORGANIZATION_PATH = 'acme'
  OWNER_USERNAME = 'acme-owner'
  MEMBERS_COUNT = 3
  GROUP_PATH = 'website'
  PROJECT_PATH = 'frontend'

  def seed!
    return if Organizations::Organization.exists?(path: ORGANIZATION_PATH)

    organization = create_organization
    return unless organization

    owner = create_user(
      organization, :owner, username: OWNER_USERNAME, name: 'Acme Owner', password: Gitlab::Seeder.admin_password)
    MEMBERS_COUNT.times { create_user(organization, :default) }

    create_project(owner, create_group(owner, organization))

    # Marked last, so the records above are created without query scoping.
    organization.mark_as_isolated!

    puts "\nPassword for #{OWNER_USERNAME} is the initial password of the administrator. " \
      "Password for the other users of the #{ORGANIZATION_PATH} organization is: #{random_password}"
  end

  private

  def create_organization
    organization = Organizations::Organization.new(path: ORGANIZATION_PATH, name: 'Acme')
    return organization if organization.save

    # A self-managed instance outside dev and test keeps only the default organization, and that
    # is the one refusal worth skipping. Any other is a fault and stops the seed.
    single_organization_only = organization.errors.added?(
      :base, s_('Organization|Only one organization is allowed on this instance.'))
    raise ActiveRecord::RecordInvalid, organization unless single_organization_only

    warn "\nSkipping isolated organization seeds: #{organization.errors.full_messages.to_sentence}"
  end

  def create_user(
    organization, access_level, username: Gitlab::Faker::Internet.unique_username, name: FFaker::Name.name,
    password: random_password)
    user = User.create!(
      username: username,
      name: name,
      email: "#{username}@example.com",
      confirmed_at: Time.current,
      password: password,
      organization: organization
    ) do |new_user|
      new_user.assign_personal_namespace(organization)
    end

    organization.organization_users.create!(user: user, access_level: access_level)
    print '.'

    user
  end

  def create_group(owner, organization)
    response = Groups::CreateService.new(
      owner,
      name: GROUP_PATH,
      path: GROUP_PATH,
      visibility_level: Gitlab::VisibilityLevel::PRIVATE,
      organization_id: organization.id
    ).execute
    group = response[:group]
    raise ActiveRecord::RecordInvalid, group if response.error?

    print '.'

    group
  end

  def create_project(owner, group)
    project = within_seed_transaction do
      Projects::CreateService.new(
        owner,
        name: PROJECT_PATH,
        path: PROJECT_PATH,
        namespace_id: group.id,
        visibility_level: Gitlab::VisibilityLevel::PRIVATE,
        initialize_with_readme: true
      ).execute
    end
    # The service also reports failures of its post-create steps, such as the README commit, here.
    raise ActiveRecord::RecordInvalid, project if project.errors.any?

    print '.'
  end

  # @note Seed-Fu runs this fixture in a transaction. The project's inline jobs take leases and
  #   write to other databases, which these checks would otherwise reject.
  def within_seed_transaction(&block)
    Gitlab::ExclusiveLease.skipping_transaction_check do
      Sidekiq::Worker.skipping_transaction_check do
        Gitlab::Database::QueryAnalyzers::PreventCrossDatabaseModification
          .allow_cross_database_modification_within_transaction(
            url: 'https://gitlab.com/gitlab-org/gitlab/-/work_items/644214', &block)
      end
    end
  end

  def random_password
    @random_password ||= SecureRandom.hex.slice(0, 16)
  end
end

Sidekiq::Testing.inline! do
  Gitlab::Seeder.quiet do
    puts "\nGenerating isolated organization data"

    Gitlab::Seeder::IsolatedOrganization.new.seed!
  end
end
# rubocop:enable Rails/Output
