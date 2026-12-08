# frozen_string_literal: true

module Gitlab
  module Chat
    module Responder
      class Slack < Responder::Base
        include Gitlab::Utils::StrongMemoize

        SUCCESS_COLOR = '#B3ED8E'
        FAILURE_COLOR = '#FF5640'
        RESPONSE_TYPE = :in_channel

        # Slack breaks messages apart if they're around 4 KB in size. We use a
        # slightly smaller limit here to account for user mentions.
        MESSAGE_SIZE_LIMIT = 3.5.kilobytes

        COMMAND_TEXT_LIMIT = 500

        THREAD_PARENT_FORMATS = {
          running: ':hourglass_flowing_sand: Running %{command} in %{project} by %{user} · %{link}',
          passed: ':white_check_mark: %{command} passed in %{project} by %{user} · %{link}',
          failed: ':x: %{command} failed in %{project} by %{user} · %{link}'
        }.freeze

        # Sends a response back to Slack
        #
        # output - The output to send back to Slack, as a Hash.
        def send_response(output)
          response = Integrations::Clients::HTTP.post(
            pipeline.chat_data.response_url,
            {
              headers: { Accept: 'application/json' },
              body: output.to_json
            }
          )

          unless response.success?
            Gitlab::AppLogger.warn(
              message: 'Posting chat response failed',
              error_message: response.message,
              code: response.code
            )
          end

          response
        end

        # Sends the output for a build that completed successfully.
        #
        # output - The output produced by the chat command.
        def success(output)
          update_thread_parent(:passed)

          if output.empty?
            Gitlab::AppLogger.info(message: 'Chat pipeline successful, but output is empty')
            return
          end

          respond(
            text: message_text(limit_output(output)),
            response_type: RESPONSE_TYPE
          )
        end

        # Sends the output for a build that failed.
        def failure
          update_thread_parent(:failed)

          respond(
            text: message_text("<#{build_url}|Sorry, the build failed!>"),
            response_type: RESPONSE_TYPE
          )
        end

        # Returns the output to send back after a command has been scheduled.
        def scheduled_output
          # Ephemeral hides the command echo, which the status message now
          # shows. Slack rejects an ephemeral response without text.
          if post_thread_parent
            return { response_type: :ephemeral, text: "Running #{job_name}. The output appears in the thread." }
          end

          # We return an empty message so that Slack still shows the input
          # command, without polluting the channel with standard "The job has
          # been scheduled" (or similar) responses.
          { text: '' }
        end

        private

        def respond(message)
          return if threaded? && post_thread_reply(message[:text])

          send_response(message)
        end

        def post_thread_parent
          return false unless Feature.enabled?(:chatops_slack_threaded_replies, project)
          return false unless slack_integration && chat_data.channel_xid.present?

          response = slack_api.post_message(channel: chat_data.channel_xid, text: thread_parent_text(:running))
          return false unless response['ok']

          return true if chat_data.update(channel_xid: response['channel'], thread_ts: response['ts'])

          Gitlab::AppLogger.warn(
            message: 'Saving ChatOps Slack thread failed',
            error_message: chat_data.errors.full_messages.to_sentence
          )

          false
        end

        def post_thread_reply(text)
          slack_api.post_message(channel: chat_data.channel_xid, thread_ts: chat_data.thread_ts, text: text)['ok']
        end

        def update_thread_parent(status)
          return unless threaded?

          slack_api.update_message(
            channel: chat_data.channel_xid, ts: chat_data.thread_ts, text: thread_parent_text(status)
          )
        end

        def threaded?
          chat_data.thread_ts.present? && slack_integration.present?
        end

        def thread_parent_text(status)
          format(
            THREAD_PARENT_FORMATS.fetch(status),
            command: command_text,
            project: "`#{project.full_path}`",
            user: "`@#{chat_data.chat_name.user.username}`",
            link: "<#{build_url}|job>"
          )
        end

        def command_text
          "`#{plain_text([build.name, chat_data.chat_input].compact_blank.join(' ')).truncate(COMMAND_TEXT_LIMIT)}`"
        end

        def job_name
          "`#{plain_text(build.name)}`"
        end

        def plain_text(text)
          SlackMarkdownSanitizer.sanitize(text).delete('`').squish
        end

        # @note The bot token must belong to the workspace the command came from.
        def slack_integration
          integration = project.gitlab_slack_application_integration
          return unless integration&.active?

          installation = integration.slack_integration

          installation if installation&.bot_access_token.present? &&
            installation.team_id == chat_data.chat_name.team_id
        end
        strong_memoize_attr :slack_integration

        def slack_api
          ::Slack::API.new(slack_integration)
        end
        strong_memoize_attr :slack_api

        def chat_data
          pipeline.chat_data
        end

        def limit_output(output)
          if output.bytesize <= MESSAGE_SIZE_LIMIT
            output
          else
            "<#{build_url}|The output is too large to be sent back directly!>"
          end
        end

        def mention_user
          "<@#{pipeline.chat_data.chat_name.chat_id}>"
        end

        def message_text(output)
          "#{mention_user}: #{output}"
        end

        def build_url
          ::Gitlab::Routing.url_helpers.project_build_url(project, build)
        end
      end
    end
  end
end
