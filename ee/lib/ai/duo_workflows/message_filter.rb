# frozen_string_literal: true

module Ai
  module DuoWorkflows
    module MessageFilter
      class << self
        def filter(messages, kinds: nil, search: nil, include_pending_requests: false)
          matcher = MessageText.matcher(search)
          return messages if kinds.blank? && matcher.nil?

          first_pending = include_pending_requests ? first_pending_request_index(messages) : messages.size

          messages.select.with_index do |message, index|
            index >= first_pending ||
              (MessageKind.matches?(message, kinds) && MessageText.matches?(message, matcher))
          end
        end

        private

        def first_pending_request_index(messages)
          index = messages.size
          index -= 1 while index > 0 && messages[index - 1].message_type == 'request'
          index
        end
      end
    end
  end
end
