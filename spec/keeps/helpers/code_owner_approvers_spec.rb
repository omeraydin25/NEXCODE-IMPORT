# frozen_string_literal: true

require 'fast_spec_helper'
require './keeps/helpers/code_owner_approvers'

RSpec.describe Keeps::Helpers::CodeOwnerApprovers, feature_category: :tooling do
  let(:busy) { [] }
  let(:available) { ->(username) { busy.exclude?(username) } }
  let(:ids) { Hash.new { |hash, username| hash[username] = hash.size + 1 } }

  def user(username)
    { 'id' => ids[username], 'username' => username }
  end

  def rule(*usernames, required: 1, approved_by: [], approved: false)
    {
      'approved' => approved,
      'approvals_required' => required,
      'approved_by' => approved_by.map { |username| user(username) },
      'eligible_approvers' => usernames.map { |username| user(username) }
    }
  end

  def pick(rules, seed: 'seed')
    described_class.new(rules, available: available, seed: seed).pick.map { |picked| picked['username'] }
  end

  it 'picks one user who covers every rule over one user per rule' do
    rules = [rule('a', 'shared'), rule('b', 'shared'), rule('c', 'shared')]

    expect(pick(rules)).to eq(%w[shared])
  end

  it 'picks the smallest set when no single user covers every rule' do
    rules = [rule('ab', 'a'), rule('ab', 'b'), rule('cd', 'c'), rule('cd', 'd')]

    expect(pick(rules)).to match_array(%w[ab cd])
  end

  it 'finds the smallest set where picking the widest user first would not' do
    # `wide` covers the most rules, but picking it still needs `left` and `right` for the rest.
    rules = [
      rule('wide', 'left'), rule('wide', 'left'), rule('left'),
      rule('wide', 'right'), rule('wide', 'right'), rule('right')
    ]

    expect(pick(rules)).to match_array(%w[left right])
  end

  context 'with rules that need more than one approval' do
    it 'picks different users' do
      expect(pick([rule('a', 'b', 'c', required: 2)]).uniq.size).to eq(2)
    end

    it 'shares users between rules where it can' do
      rules = [rule('a', 'b', 'c', required: 2), rule('a', 'b', 'd', required: 2)]

      expect(pick(rules)).to match_array(%w[a b])
    end

    it 'moves on to another group when a group has no one left' do
      # `shared` covers both rules, but the first rule needs a second, different user.
      expect(pick([rule('shared', 'a', required: 2), rule('shared')])).to match_array(%w[shared a])
    end

    it 'picks everyone when a rule has fewer approvers than it needs' do
      expect(pick([rule('a', 'b', required: 3)])).to match_array(%w[a b])
    end
  end

  context 'with approvals already given' do
    it 'does not pick users who already approved' do
      seeds = %w[one two three four five six]

      picks = seeds.map { |seed| pick([rule('a', 'b', required: 2, approved_by: %w[a])], seed: seed) }

      expect(picks.uniq).to eq([%w[b]])
    end

    it 'skips rules that have enough approvals' do
      expect(pick([rule('a', 'b', approved_by: %w[a])])).to be_empty
    end

    it 'skips rules that GitLab reports as approved' do
      expect(pick([rule('a', approved: true)])).to be_empty
    end
  end

  it 'skips optional rules' do
    expect(pick([rule('a', required: 0)])).to be_empty
  end

  it 'returns no one when there are no rules' do
    expect(pick([])).to be_empty
  end

  it 'returns no one when a rule lists no approvers' do
    expect(pick([rule])).to be_empty
  end

  context 'with busy users' do
    let(:busy) { %w[shared busy] }

    it 'picks available users over a busy one who covers more rules' do
      expect(pick([rule('a', 'shared'), rule('b', 'shared')])).to match_array(%w[a b])
    end

    it 'falls back to a busy user when a rule has no available approvers' do
      expect(pick([rule('shared'), rule('a')])).to match_array(%w[shared a])
    end

    it 'prefers available users when a rule has too few of them' do
      expect(pick([rule('a', 'busy', 'shared', required: 2)])).to include('a')
    end
  end

  context 'when several users are equally good' do
    let(:rules) { [rule('a', 'b', 'c', 'd', 'e', 'f')] }

    it 'picks the same user for the same seed' do
      picks = Array.new(3) { pick(rules, seed: 'one') }

      expect(picks.uniq.size).to eq(1)
    end

    it 'spreads picks across seeds' do
      picks = %w[one two three four five six seven eight].map { |seed| pick(rules, seed: seed) }

      expect(picks.uniq.size).to be > 1
    end
  end
end
