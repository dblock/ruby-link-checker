# frozen_string_literal: true

require 'spec_helper'

describe LinkChecker::UrlRewrites do
  def targets(rules, url)
    LinkChecker::UrlRewrites.rewrite(rules, URI(url))&.targets&.map { |target| [target.uri.to_s, target.headers] }
  end

  describe LinkChecker::UrlRewrites::NPM do
    let(:accept) { { 'Accept' => LinkChecker::UrlRewrites::NPM::ACCEPT } }

    %w[
      https://www.npmjs.com/package/eslint
      https://npmjs.com/package/eslint/
      https://www.npmjs.com/eslint
      http://WWW.NPMJS.COM/package/eslint?activeTab=readme
    ].each do |url|
      it "checks #{url} with the registry" do
        expect(targets([described_class], url)).to eq [['https://registry.npmjs.org/eslint', accept]]
      end
    end

    it 'checks scoped packages, with and without /package' do
      expect(targets([described_class], 'https://www.npmjs.com/package/@eslint/js')).to eq [
        ['https://registry.npmjs.org/@eslint/js', accept]
      ]
      expect(targets([described_class], 'https://www.npmjs.com/@eslint/js')).to eq [
        ['https://registry.npmjs.org/@eslint/js', accept]
      ]
    end

    it 'checks every package of an npm trends comparison' do
      %w[https://npmtrends.com/eslint-vs-prettier https://www.npmtrends.com/eslint-vs-prettier/].each do |url|
        expect(targets([described_class], url).map(&:first)).to eq %w[
          https://registry.npmjs.org/eslint https://registry.npmjs.org/prettier
        ]
      end
    end

    it 'ignores other npm pages and hosts' do
      %w[
        https://www.npmjs.com/ https://www.npmjs.com/~dblock https://www.npmjs.com/package/eslint/v/9.0.0
        https://docs.npmjs.com/cli https://www.example.org/package/eslint https://npmtrends.com/
      ].each do |url|
        expect(targets([described_class], url)).to be_nil
      end
    end
  end

  describe '.rewrite' do
    it 'rewrites with a pattern rule, its groups, and its headers' do
      rule = { match: %r{\Ahttps://([^/]+)/wiki/(.+)\z}, to: 'https://\\1/api/\\2', headers: { 'X-Api' => '1' } }
      rewrite = described_class.rewrite([rule], URI('https://www.example.org/wiki/Page'))
      expect(rewrite.targets.map { |target| [target.uri.to_s, target.headers] }).to eq [
        ['https://www.example.org/api/Page', { 'X-Api' => '1' }]
      ]
      expect(rewrite.fallback).to be false
      named = { match: %r{/wiki/(?<page>.+)\z}, to: '/api/\\k<page>' }
      expect(targets([named], 'https://www.example.org/wiki/Page')).to eq [['https://www.example.org/api/Page', {}]]
    end

    it 'uses the first rule that matches' do
      rules = [->(_uri) {}, { match: /old/, to: 'new', fallback: true }, { match: /old/, to: 'other' }]
      rewrite = described_class.rewrite(rules, URI('https://www.example.org/old'))
      expect([rewrite.targets.map { |target| target.uri.to_s }, rewrite.fallback]).to eq [
        ['https://www.example.org/new'], true
      ]
    end

    a = 'https://www.example.org/a'
    b = 'https://www.example.org/b'
    {
      'a URL' => [a, [[a, {}]]],
      'a URI' => [URI(a), [[a, {}]]],
      'a list of URLs' => [[a, b], [[a, {}], [b, {}]]],
      'a URL and headers' => [[a, { accept: 'text/html' }], [[a, { 'accept' => 'text/html' }]]],
      'a list of URLs and headers' => [[[a, { 'X' => '1' }], b], [[a, { 'X' => '1' }], [b, {}]]]
    }.each do |name, (value, expected)|
      it "accepts #{name} from a callable" do
        expect(targets([->(_uri) { value }], 'https://www.example.org/')).to eq expected
      end
    end

    it 'passes the parsed URL to callables' do
      expect(targets([->(uri) { "https://mirror.example.org#{uri.path}" }], 'https://www.example.org/x')).to eq [
        ['https://mirror.example.org/x', {}]
      ]
    end

    it 'does not rewrite without a matching rule or targets' do
      expect(targets([{ match: /other/, to: 'x' }, ->(_uri) { [] }], 'https://www.example.org/')).to be_nil
    end

    it 'rejects rewrites to invalid URLs and headers' do
      uri = URI('https://www.example.org/')
      invalid = ['mailto:someone@example.org', '/relative', 'http://[invalid', ['https://www.example.org/', { 'X' => 1 }]]
      invalid.each do |value|
        expect { described_class.rewrite([->(_uri) { value }], uri) }.to raise_error ArgumentError, /Invalid URL rewrite/
      end
    end
  end

  describe '.valid_rule?' do
    it 'accepts callables and pattern rules' do
      expect(described_class.valid_rule?(LinkChecker::UrlRewrites::NPM)).to be true
      expect(described_class.valid_rule?({ match: /x/, to: 'y', headers: { 'A' => 'b' }, fallback: true })).to be true
    end

    it 'rejects invalid rules' do
      [{ match: 'x', to: 'y' }, { match: /x/ }, { match: /x/, to: 'y', other: 1 }, { match: /x/, to: 'y', fallback: 1 },
       { match: /x/, to: 'y', headers: { 'A' => 1 } }, 'rule'].each do |rule|
        expect(described_class.valid_rule?(rule)).to be false
      end
    end
  end
end
