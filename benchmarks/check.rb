# frozen_string_literal: true

# Compares the checkers on a fixed set of URLs, with network requests.
#
#   bundle exec ruby -Ilib benchmarks/check.rb

require 'net/http'
require 'typhoeus'
require 'async'
require 'async/http'
require 'ruby-link-checker'

input = File.readlines(File.join(__dir__, 'data/opensearch.org/small.txt')).map(&:strip)

CHECKERS = [
  # LinkChecker::Net::HTTP::Checker,
  LinkChecker::Typhoeus::Hydra::Checker,
  LinkChecker::Async::HTTP::Checker
].freeze

CHECKERS.each do |checker_klass|
  checker = checker_klass.new
  checker.logger.level = Logger::INFO
  case checker
  when LinkChecker::Typhoeus::Hydra::Checker
    checker.timeout = 5 # 1/12th of the default 60s
    checker.connecttimeout = 1 # 1/10th of the default 10s
  else
    checker.read_timeout = 5
    checker.open_timeout = 5
  end
  wall = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  cpu = Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID)
  input.each { |url| checker.check(url) }
  checker.run if checker.respond_to?(:run)
  wall = Process.clock_gettime(Process::CLOCK_MONOTONIC) - wall
  cpu = Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID) - cpu
  counts = checker.results.transform_values(&:size)
  puts format('%<name>s: %<wall>.2fs wall, %<cpu>.2fs CPU %<counts>s', name: checker_klass.name, wall:, cpu:, counts:)
end
