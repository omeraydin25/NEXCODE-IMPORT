# frozen_string_literal: true

module Search
  module Zoekt
    class TaskPresenterService
      include Gitlab::Loggable

      attr_reader :node, :concurrency_limit

      def self.execute(...)
        new(...).execute
      end

      def initialize(node)
        @node = node
        @concurrency_limit = node.concurrency_limit
      end

      def execute
        delete_only = node.watermark_exceeded_critical?
        if delete_only
          logger.warn(build_structured_payload(
            message: 'Node watermark exceeded critical threshold. Only presenting delete tasks',
            meta: node.metadata_json
          ))
        end

        tasks = zoekt_tasks(delete_only)
        processed_identifiers = Set.new

        [].tap do |payload|
          if !delete_only && Feature.enabled?(:zoekt_prioritize_delete_tasks, :instance)
            present_tasks(tasks.delete_repo, payload, processed_identifiers)
            tasks = tasks.not_delete_repo
          end

          present_tasks(tasks, payload, processed_identifiers)
        end
      end

      def zoekt_tasks(delete_only)
        rel = node.tasks.preload_namespace_settings
        return rel.none if ::Gitlab::CurrentSettings.zoekt_indexing_paused?
        return rel.delete_repo if delete_only

        rel
      end

      private

      def present_tasks(tasks, payload, processed_identifiers)
        return if payload.size >= concurrency_limit

        tasks.each_task_for_processing(
          limit: concurrency_limit - payload.size, processed_identifiers: processed_identifiers
        ) do |task|
          payload << TaskSerializerService.execute(task, node)
        end
      end

      def logger
        @logger ||= ::Search::Zoekt::Logger.build
      end
    end
  end
end
