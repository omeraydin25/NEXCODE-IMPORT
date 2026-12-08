# frozen_string_literal: true

module Gitlab
  module Diff
    module Rendered
      module Notebook
        class DiffFile < Gitlab::Diff::File
          include Gitlab::Diff::Rendered::Notebook::DiffFileHelper
          include Gitlab::Utils::StrongMemoize

          RENDERED_TIMEOUT_BACKGROUND = 10.seconds
          BACKGROUND_EXECUTION = 'background'
          FOREGROUND_EXECUTION = 'foreground'
          LOG_IPYNBDIFF_GENERATED = 'IPYNB_DIFF_GENERATED'
          LOG_IPYNBDIFF_TIMEOUT = 'IPYNB_DIFF_TIMEOUT'
          LOG_IPYNBDIFF_INVALID = 'IPYNB_DIFF_INVALID'
          LOG_IPYNBDIFF_TRUNCATED = 'IPYNB_DIFF_TRUNCATED'
          LOG_IPYNBDIFF_FAILED = 'IPYNB_DIFF_FAILED'
          LOG_IPYNBDIFF_OVER_LIMITS = 'IPYNB_DIFF_OVER_LIMITS'
          LOG_IPYNBDIFF_HIGHLIGHT_TIMEOUT = 'IPYNB_DIFF_HIGHLIGHT_TIMEOUT'
          IPYNB_DIFF_OPTIONS = { raise_if_invalid_nb: true, diffy_opts: { include_diff_info: true } }.freeze
          # About 6x the lines of a 512 KB notebook of ordinary code; one-character-per-line notebooks exceed it.
          RENDERED_LIMITS = { max_lines: 100_000 }.freeze

          RenderedHighlight = Struct.new(:lines, :timed_out)

          attr_reader :source_diff

          delegate :repository, :diff_refs, :fallback_diff_refs, :unfolded, :unique_identifier,
            to: :source_diff

          def initialize(diff_file)
            @source_diff = diff_file
          end

          def old_blob
            return unless notebook_diff

            strong_memoize(:old_blob) { ::Blobs::Notebook.decorate(source_diff.old_blob, notebook_diff.from.as_text) }
          end

          def new_blob
            return unless notebook_diff

            strong_memoize(:new_blob) { ::Blobs::Notebook.decorate(source_diff.new_blob, notebook_diff.to.as_text) }
          end

          def diff
            strong_memoize(:diff) { transformed_diff }
          end

          def has_renderable?
            !notebook_diff.nil? && diff.diff.present?
          end

          def rendered
            notebook_diff ? self : nil
          end

          def rendered?
            true
          end

          def highlighted_diff_lines
            strong_memoize(:highlighted_diff_lines) do
              lines = rendered_highlight.lines
              lines_in_source = lines_in_source_diff(
                source_diff.diff_lines, source_diff.deleted_file?, source_diff.new_file?
              )

              lines.zip(line_positions_at_source_diff(lines, transformed_blocks))
                   .map { |line, positions| mutate_line(line, positions, lines_in_source) }
            end
          end

          def highlighted_diff_lines=(value)
            super

            # strong_memoize keeps a nil value, but the unfold sets nil to highlight the lines again.
            return unless value.nil?

            clear_memoization(:highlighted_diff_lines)
            clear_memoization(:rendered_highlight)
          end

          # @note A timed-out highlight shows plain lines, which Gitlab::Diff::HighlightCache keeps while it is read.
          def highlight_cacheable?
            !rendered_highlight.timed_out
          end

          def diff_lines_with_match_tail
            lines = highlighted_diff_lines

            return [] if lines.empty?
            return [] if blob.nil?

            lines
          end
          strong_memoize_attr(:diff_lines_with_match_tail)

          private

          def notebook_diff
            strong_memoize(:notebook_diff) do
              if source_diff.old_blob&.truncated? || source_diff.new_blob&.truncated?
                log_event(LOG_IPYNBDIFF_TRUNCATED)
                next
              end

              diff_cache ? diff_cache.fetch { render_notebook_diff } : render_notebook_diff
            rescue Timeout::Error => e
              rendered_timeout.increment(source: Gitlab::Runtime.sidekiq? ? BACKGROUND_EXECUTION : FOREGROUND_EXECUTION)
              log_event(LOG_IPYNBDIFF_TIMEOUT, e)
            rescue IpynbDiff::InvalidNotebookError => e
              log_event(LOG_IPYNBDIFF_INVALID, e)
            rescue IpynbDiff::TransformedNotebookTooLargeError => e
              log_event(LOG_IPYNBDIFF_OVER_LIMITS, e, lines: e.lines, bytes: e.bytes)
            rescue IpynbDiff::DiffError => e
              log_event(LOG_IPYNBDIFF_FAILED, e)
            end
          end

          def render_notebook_diff
            Gitlab::RenderTimeout.timeout(background: RENDERED_TIMEOUT_BACKGROUND) do
              IpynbDiff.diff(source_diff.old_blob&.data, source_diff.new_blob&.data,
                **IPYNB_DIFF_OPTIONS, interruptible: true, limits: RENDERED_LIMITS)&.tap do |notebook_diff|
                # The text diff is lazy: compute it inside the timeout, which kills its process at the limit.
                notebook_diff.diff
                log_event(LOG_IPYNBDIFF_GENERATED)
              end
            end
          end

          def diff_cache
            project = repository&.project
            return unless project

            DiffCache.new(project: project, old_blob: source_diff.old_blob, new_blob: source_diff.new_blob)
          end
          strong_memoize_attr :diff_cache

          def rendered_highlight
            # Without diff refs the lines are only escaped; after an unfold they would replace the folded entry.
            cache = diff_cache if diff_refs && !unfolded?
            cached = cache&.read_highlight([old_path, new_path])

            if cached && cached[:rich_texts].size == diff_lines.size
              return RenderedHighlight.new(lines_with_rich_texts(cached[:rich_texts]), cached[:timed_out])
            end

            highlight_within_timeout.tap do |highlight|
              rich_texts = highlight.lines.map(&:rich_text)
              cache&.write_highlight([old_path, new_path], rich_texts, timed_out: highlight.timed_out)
            end
          end
          strong_memoize_attr :rendered_highlight

          def highlight_within_timeout
            # The plain highlight reads .gitattributes through Gitaly. Load them now; a timeout must not stop an RPC.
            repository&.attributes(file_path)

            lines = Gitlab::RenderTimeout.timeout(background: RENDERED_TIMEOUT_BACKGROUND) do
              Gitlab::Diff::Highlight.new(self, repository: repository).highlight
            end

            RenderedHighlight.new(lines, false)
          rescue Timeout::Error
            highlight_timeout.increment(source: Gitlab::Runtime.sidekiq? ? BACKGROUND_EXECUTION : FOREGROUND_EXECUTION)
            log_event(LOG_IPYNBDIFF_HIGHLIGHT_TIMEOUT, Labkit::Fields::GL_PROJECT_ID => repository&.project&.id)
            escaped = diff_lines.map { |line| ERB::Util.html_escape(line.text) unless line.meta? }

            RenderedHighlight.new(lines_with_rich_texts(escaped), true)
          end

          def lines_with_rich_texts(rich_texts)
            diff_lines.zip(rich_texts).map do |line, rich_text|
              line.dup.tap { |copy| copy.rich_text = rich_text }
            end
          end

          def transformed_diff
            return unless notebook_diff

            diff = source_diff.diff.clone
            diff.diff = strip_diff_frontmatter(notebook_diff.to_s(:text))
            diff
          end

          def transformed_blocks
            { from: notebook_diff.from.blocks, to: notebook_diff.to.blocks }
          end

          def rendered_timeout
            @rendered_timeout ||= Gitlab::Metrics.counter(
              :ipynb_semantic_diff_timeouts_total,
              'Counts the times notebook diff rendering timed out'
            )
          end

          def highlight_timeout
            @highlight_timeout ||= Gitlab::Metrics.counter(
              :ipynb_diff_highlight_timeouts_total,
              'Counts the times the highlight of a rendered notebook diff timed out'
            )
          end

          def log_event(message, error = nil, **fields)
            Gitlab::AppLogger.info({ message: message, **fields })
            Gitlab::ErrorTracking.log_exception(error) if error
            nil
          end

          def mutate_line(line, mapped_positions, source_diff_lines)
            line.old_pos, line.new_pos = mapped_positions

            # Lines that do not appear on the original diff should not be commentable
            unless source_diff_lines[:to].include?(line.new_pos) || source_diff_lines[:from].include?(line.old_pos)
              line.type = "#{line.type || 'unchanged'}-nomappinginraw"
            end

            line.line_code = line_code(line)

            line.rich_text = image_as_rich_text(line.text) || line.rich_text

            line
          end
        end
      end
    end
  end
end
