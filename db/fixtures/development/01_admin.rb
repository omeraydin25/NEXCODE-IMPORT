require './spec/support/sidekiq_middleware'

Gitlab::Seeder.quiet do
  if User.admins.exists?
    puts 'Admin user already exists, skipping'
    return
  end

  organization = Gitlab::DatabaseImporters::AdminOrganizationImporter.organization_for_admin

  password = Gitlab::Seeder.admin_password
  # When password is set via environment variable, don't force reset on first login.
  # Otherwise, expire password immediately to require reset.
  password_expires_at = DateTime.now unless Gitlab::Seeder.admin_password_from_env

  admin = User.create!(
    name: 'Administrator',
    email: "gitlab_admin_#{SecureRandom.hex(3)}@example.com",
    username: ENV['GITLAB_ROOT_USERNAME'].presence ||
      Gitlab::DatabaseImporters::AdminOrganizationImporter.default_username_for(organization),
    password: password,
    admin: true,
    confirmed_at: DateTime.now,
    password_expires_at: password_expires_at,
    organization: organization
  ) do |user|
    user.assign_personal_namespace(organization)
  end

  ::Organizations::OrganizationUser.create_owner(organization, admin)

  print '.'
end
