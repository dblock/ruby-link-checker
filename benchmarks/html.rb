# frozen_string_literal: true

# Measures scanning pages for fragment targets and meta refreshes, without network requests.
#
#   bundle exec ruby -Ilib benchmarks/html.rb

require 'ruby-link-checker'

page = File.read(File.expand_path('../spec/fixtures/github_readme.html', __dir__))
pages = { 'GitHub README' => [page, 500], 'Large page' => [page * 20, 25] }

%i[anchors meta_refresh].each do |method|
  pages.each do |name, (html, count)|
    LinkChecker::HTML.public_send(method, html)
    start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    count.times { LinkChecker::HTML.public_send(method, html) }
    elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - start
    size = html.bytesize / 1024
    ms = elapsed * 1000 / count
    puts format('%<method>s, %<name>s (%<size>d KB): %<ms>.2f ms per page', method:, name:, size:, ms:)
  end
end
