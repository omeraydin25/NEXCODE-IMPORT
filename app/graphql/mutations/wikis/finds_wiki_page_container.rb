# frozen_string_literal: true

module Mutations
  module Wikis
    module FindsWikiPageContainer
      extend ActiveSupport::Concern

      private

      def find_container(id)
        authorized_find!(id: id)
      end
    end
  end
end
