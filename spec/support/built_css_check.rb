# frozen_string_literal: true

# Without the email CSS that `yarn build:css` builds, mailer specs render emails unstyled
# instead of failing.

# The fixtures mapping job records which fixture each spec writes without running it,
# so it renders nothing and has no compiled assets to check.
return if ENV['GENERATE_FRONTEND_FIXTURES_MAPPING'] == 'true'

RSpec.configure do |config|
  config.when_first_matching_example_defined(type: :mailer) do
    config.before(:suite) do
      # Without live compilation, the assets come precompiled from the CI assets job.
      next unless Rails.application.config.assets.compile
      next if Rails.application.assets.find_asset('mailers/mailer.css')

      abort <<~MESSAGE
        Mailer specs need the email CSS to have been built once, or emails render
        without their styles.

        Build it with:

          yarn build:css

        then run RSpec again.
      MESSAGE
    end
  end
end
