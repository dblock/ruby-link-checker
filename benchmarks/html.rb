# frozen_string_literal: true

# Measures scanning pages for fragment targets, without network requests.
#
#   bundle exec ruby -Ilib benchmarks/html.rb

require 'ruby-link-checker'

page = File.read(File.expand_path('../spec/fixtures/github_readme.html', __dir__))
pages = { 'GitHub README' => [page, 500], 'Large page' => [page * 20, 25] }

pages.each do |name, (html, count)|
  LinkChecker::HTML.anchors(html)
  start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  count.times { LinkChecker::HTML.anchors(html) }
  elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - start
  size = html.bytesize / 1024
  puts format('anchors, %<name>s (%<size>d KB): %<ms>.2f ms per page', name:, size:, ms: elapsed * 1000 / count)
end
