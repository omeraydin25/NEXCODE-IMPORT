# frozen_string_literal: true

require 'fast_spec_helper'
require 'rouge'

unless defined?(RougeJavascriptCallLookaheadPatch)
  require_relative '../../config/initializers/rouge_javascript_call_lookahead_patch'
end

RSpec.describe 'rouge_javascript_call_lookahead_patch', feature_category: :markdown do
  def lex(lexer, source)
    lexer.new.lex(source).map { |token, value| [token.qualname, value] }
  end

  def rule_regexps(state)
    state.rules.grep(Rouge::RegexLexer::Rule).map(&:re)
  end

  def slow_regexps(regexps)
    regexps.select do |regexp|
      regexp.options.anybits?(Regexp::MULTILINE) && regexp.source.include?(RougeJavascriptCallLookaheadPatch::SLOW_LOOKAHEAD)
    end
  end

  describe 'RougeJavascriptCallLookaheadPatch.rewrite' do
    subject(:rewrite) { RougeJavascriptCallLookaheadPatch.rewrite(regexp) }

    context 'with a lookahead to the rest of the input' do
      let(:regexp) { /(\w+)[ \t]*(?=(\(.*\)))/m }

      it { is_expected.to eq(/(\w+)[ \t]*(?=(\([^)]*\)))/m) }
    end

    context 'with a lookahead to the rest of the line' do
      let(:regexp) { /function(?=(\(.*\)))/ }

      it { is_expected.to eq(regexp) }
    end

    context 'with any other regular expression' do
      let(:regexp) { /\s+/m }

      it { is_expected.to eq(regexp) }
    end
  end

  describe 'lexers that use the patch' do
    def compiled_regexp(parent)
      lexer = Class.new(parent) { state(:probe) { rule %r{(\w+)(?=(\(.*\)))}m, Rouge::Token['Name'] } }
      rule_regexps(lexer.get_state(:probe)).first
    end

    it 'rewrites the rules of JavaScript lexers' do
      expect(compiled_regexp(Rouge::Lexers::Javascript)).to eq(/(\w+)(?=(\([^)]*\)))/m)
    end

    it 'leaves the rules of other lexers' do
      expect(compiled_regexp(Rouge::RegexLexer)).to eq(/(\w+)(?=(\(.*\)))/m)
    end
  end

  describe 'Rouge::Lexers::Javascript' do
    it 'defines no multiline rule with the slow lookahead' do
      lexers = [Rouge::Lexers::Javascript, Rouge::Lexers::Typescript, Rouge::Lexers::JSX]
      regexps = lexers.flat_map do |lexer|
        lexer.state_definitions.keys.flat_map { |name| rule_regexps(lexer.get_state(name)) }
      end

      expect(slow_regexps(regexps)).to be_empty
    end

    it 'lexes the same tokens as unpatched Rouge' do
      source = <<~JS
        class Foo extends Bar {}
        function load(a) {}
        if (ready) Vue.use(Store({ key: 1 }));
      JS

      expect(lex(Rouge::Lexers::Javascript, source)).to eq([
        ['Keyword.Declaration', 'class'], ['Text', ' '], ['Name.Class', 'Foo'], ['Text', ' '],
        ['Keyword.Declaration', 'extends'], ['Text', ' '], ['Name.Class', 'Bar'], ['Text', ' '],
        ['Punctuation', '{}'], ['Text', "\n"],
        ['Keyword.Declaration', 'function'], ['Text', ' '], ['Name.Function', 'load'], ['Punctuation', '('],
        ['Name.Other', 'a'], ['Punctuation', ')'], ['Text', ' '], ['Punctuation', '{}'], ['Text', "\n"],
        ['Keyword', 'if '], ['Punctuation', '('], ['Name.Other', 'ready'], ['Punctuation', ')'], ['Text', ' '],
        ['Name.Other', 'Vue'], ['Punctuation', '.'], ['Name.Function', 'use'], ['Punctuation', '('],
        ['Name.Class', 'Store'], ['Punctuation', '({'], ['Text', ' '], ['Name.Attribute', 'key'],
        ['Punctuation', ':'], ['Text', ' '], ['Literal.Number.Integer', '1'], ['Text', ' '],
        ['Punctuation', '}));'], ['Text', "\n"]
      ])
    end

    it 'lexes a call closed on a later line as a call' do
      expect(lex(Rouge::Lexers::Javascript, "load(\n  a\n)\n").first).to eq(['Name.Function', 'load'])
    end

    it 'lexes a name before a parenthesis that is never closed as a name' do
      expect(lex(Rouge::Lexers::Javascript, 'load(')).to eq([['Name.Other', 'load'], ['Punctuation', '(']])
    end
  end

  describe 'Rouge::Lexers::Vue' do
    # Rouge hands this call to the JavaScript lexer in pieces, and the first one ends before the `)`.
    it 'lexes a name before a parenthesis that closes in a later piece as a name' do
      tokens = lex(Rouge::Lexers::Vue, "<template>\n  <p>{{ sprintf(message, { name }) }}</p>\n</template>\n")

      expect(tokens).to include(['Name.Other', 'sprintf'])
    end
  end

  describe 'unpatched Rouge::Lexers::Javascript' do
    # The definition keeps the rules as Rouge wrote them; the patch only rewrites the compiled state.
    let(:unpatched_regexps) do
      # Compiling the state loads the definition's rules, which are empty until a lexer first uses the state.
      Rouge::Lexers::Javascript.get_state(:root)
      Rouge::Lexers::Javascript.state_definitions[:root].rules.grep(Rouge::RegexLexer::Rule).map(&:re)
    end

    it 'still defines multiline rules with the slow lookahead' do
      expect(slow_regexps(unpatched_regexps)).not_to be_empty,
        'Rouge::Lexers::Javascript is fixed upstream; remove the rouge_javascript_call_lookahead_patch initializer'
    end
  end

  it 'was checked against the installed Rouge version' do
    expect(Rouge.version).to eq('5.1.0'),
      'Check the rouge_javascript_call_lookahead_patch initializer against the new Rouge, then update this version'
  end
end
