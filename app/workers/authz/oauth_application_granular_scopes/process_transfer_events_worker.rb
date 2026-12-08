# frozen_string_literal: true

module Authz
  module OauthApplicationGranularScopes
    # A group or project that moves out of an application's owning group keeps its declared
    # scope rows, and tokens still pass the scope check there, so the rows are deleted here.
    class ProcessTransferEventsWorker
      include Gitlab::EventStore::Subscriber

      data_consistency :sticky
      idempotent!
      deduplicate :until_executing, including_scheduled: true

      feature_category :permissions

      def handle_event(event)
        PruneOutsideOwnerService.new(root_namespace_id: event.data[:old_root_namespace_id]).execute
      end
    end
  end
end
