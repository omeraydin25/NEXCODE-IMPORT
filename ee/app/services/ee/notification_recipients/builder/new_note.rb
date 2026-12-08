# frozen_string_literal: true

module EE
  module NotificationRecipients # rubocop:disable Gitlab/BoundedContexts -- Existing module structure
    module Builder
      module NewNote
        extend ::Gitlab::Utils::Override

        override :acting_user
        def acting_user
          note.posting_user
        end
      end
    end
  end
end
