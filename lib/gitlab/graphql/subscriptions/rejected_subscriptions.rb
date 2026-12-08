# frozen_string_literal: true

module Gitlab
  module Graphql
    module Subscriptions
      module RejectedSubscriptions
        def self.count(subscription, reason)
          counter.increment({ subscription: subscription.to_s.underscore, reason: reason.to_s })
        end

        def self.counter
          @counter ||= Gitlab::Metrics.counter(
            :gitlab_graphql_subscription_rejected_total,
            'Number of GraphQL subscriptions rejected because the user reached the subscription cap'
          )
        end
        private_class_method :counter
      end
    end
  end
end
