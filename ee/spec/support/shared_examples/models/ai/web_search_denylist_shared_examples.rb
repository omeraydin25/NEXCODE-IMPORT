# frozen_string_literal: true

# Requires `setting` (a record whose list may be changed).
RSpec.shared_examples 'settings with a web search denylist' do
  it 'normalizes case, whitespace, wildcards, trailing dots, blanks and duplicates' do
    setting.web_search_denied_domains =
      [' Example.COM ', '*.docs.example.org', '*.*.example.net.', '', '.', 'example.com.']

    expect(setting).to be_valid
    expect(setting.web_search_denied_domains).to eq(%w[example.com docs.example.org example.net])
  end

  it 'treats nil as an empty list' do
    setting.web_search_denied_domains = nil

    expect(setting).to be_valid
    expect(setting.web_search_denied_domains).to eq([])
  end

  it 'accepts punycode domains' do
    setting.web_search_denied_domains = %w[xn--mnchen-3ya.de]

    expect(setting).to be_valid
  end

  it 'accepts up to 100 domains' do
    setting.web_search_denied_domains = Array.new(100) { |i| "domain-#{i}.com" }

    expect(setting).to be_valid
  end

  it 'rejects more than 100 domains' do
    setting.web_search_denied_domains = Array.new(101) { |i| "domain-#{i}.com" }

    expect(setting).not_to be_valid
    expect(setting.errors[:base]).to include('Each domain list can contain at most 100 domains.')
  end

  it 'rejects more than 100 domains in the database when validations are skipped' do
    setting.update!(web_search_denied_domains: [])

    expect { setting.update_column(:web_search_denied_domains, Array.new(101) { |i| "domain-#{i}.com" }) }
      .to raise_error(ActiveRecord::StatementInvalid, /web_search_denied_domains_size/)
  end

  it 'rejects domains longer than 253 characters' do
    too_long = "#{'a' * 250}.com"
    setting.web_search_denied_domains = ["#{'a' * 249}.com", too_long]

    expect(setting).not_to be_valid
    expect(setting.errors[:base]).to contain_exactly('Each domain can be at most 253 characters long.')
  end

  it 'rejects paths, URLs and IP addresses' do
    setting.web_search_denied_domains = %w[example.com/blog https://example.com 10.0.0.1 example.com]

    expect(setting).not_to be_valid
    expect(setting.errors[:base])
      .to contain_exactly('Blocked websites contain invalid domains: example.com/blog, https://example.com, 10.0.0.1')
  end

  it 'rejects ports, userinfo, single labels and non-ASCII domains' do
    setting.web_search_denied_domains = %w[example.com:8080 user@example.com localhost münchen.de]

    expect(setting).not_to be_valid
    expect(setting.errors[:base]).to contain_exactly(
      'Blocked websites contain invalid domains: example.com:8080, user@example.com, localhost, münchen.de'
    )
  end
end
