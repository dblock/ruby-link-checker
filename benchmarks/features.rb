# frozen_string_literal: true

# Measures checking links with each checker and feature, with WebMock responses instead of network requests, so that
# timings show the checkers' own overhead.
#
#   bundle exec ruby -Ilib benchmarks/features.rb [links]

require 'net/http'
require 'typhoeus'
require 'async'
require 'async/http'
require 'webmock'
require 'tmpdir'
require 'ruby-link-checker'

include WebMock::API # rubocop:disable Style/MixinUsage

WebMock.enable!

LINKS = Integer(ARGV.first || 200)
PAGE = File.read(File.expand_path('../spec/fixtures/github_readme.html', __dir__))
HTML = { 'Content-Type' => 'text/html; charset=utf-8' }.freeze
REFRESH = '<html><head><meta http-equiv="refresh" content="0; url=/target"></head><body></body></html>'

stub_request(:any, %r{\Ahttps://plain\.example\.org/}).to_return(status: 200, headers: HTML, body: '<p>Plain</p>')
stub_request(:any, %r{\Ahttps://pages\.example\.org/}).to_return(status: 200, headers: HTML, body: PAGE)
stub_request(:any, %r{\Ahttps://refresh\.example\.org/\d+}).to_return(status: 200, headers: HTML, body: REFRESH)
stub_request(:any, 'https://refresh.example.org/target').to_return(status: 200, headers: HTML, body: '<p>Target</p>')
stub_request(:any, %r{\Ahttps://registry\.npmjs\.org/}).to_return(status: 200, body: '{}')

CHECKERS = [LinkChecker::Net::HTTP::Checker, LinkChecker::Typhoeus::Hydra::Checker, LinkChecker::Async::HTTP::Checker].freeze

# Each scenario returns checker options and the links to check, given a directory for cache files.
SCENARIOS = {
  'Plain links' => ->(_) { [{}, Array.new(LINKS) { |i| "https://plain.example.org/#{i}" }] },
  'Fragments' => ->(_) { [{}, Array.new(LINKS) { |i| "https://pages.example.org/#{i}#usage" }] },
  'Fragments of one page' => lambda { |_|
    [{ deduplicate: true }, Array.new(LINKS) { |i| "https://pages.example.org/one#fragment-#{i}" }]
  },
  'Meta refresh' => ->(_) { [{ follow_meta_refresh: true }, Array.new(LINKS) { |i| "https://refresh.example.org/#{i}" }] },
  'URL rewrites' => lambda { |_|
    [{ url_rewrites: [LinkChecker::UrlRewrites::NPM] }, Array.new(LINKS) { |i| "https://www.npmjs.com/package/p#{i}" }]
  },
  'Cached fragments' => lambda { |directory|
    [{ cache: { file: File.join(directory, 'cache.json'), ttl: 3600 } },
     Array.new(LINKS) { |i| "https://pages.example.org/#{i % 10}#usage" }]
  }
}.freeze

def check(klass, options, links)
  checker = klass.new(options)
  checker.logger.level = Logger::WARN
  links.each { |url| checker.check(url) }
  checker.run if checker.respond_to?(:run)
  checker.results
end

def elapsed
  start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  yield
  Process.clock_gettime(Process::CLOCK_MONOTONIC) - start
end

puts "#{LINKS} links per scenario"
SCENARIOS.each do |scenario, setup|
  CHECKERS.each do |klass|
    Dir.mktmpdir('link-checker-benchmark-') do |directory|
      options, links = setup.call(directory)
      results = nil
      # The first run warms up, and fills the cache of the cached scenario.
      check(klass, options, links)
      seconds = elapsed { results = check(klass, options, links) }
      counts = results.transform_values(&:size).reject { |_bucket, size| size.zero? }
      puts format('%<scenario>s, %<checker>s: %<ms>.3f ms per link %<counts>s',
                  scenario:, checker: klass.name.split('::')[1..2].join('::'), ms: seconds * 1000 / links.size, counts:)
    end
  end
end
