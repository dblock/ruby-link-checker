<img alt="ruby-link-checker" src="assets/logo.svg" width="128">

Fast Ruby Link Checker
======================

[![Gem Version](http://img.shields.io/gem/v/ruby-link-checker.svg)](http://badge.fury.io/rb/ruby-link-checker)
[![Build Status](https://github.com/dblock/ruby-link-checker/actions/workflows/test.yml/badge.svg?branch=main)](https://github.com/dblock/ruby-link-checker/actions/workflows/test.yml)
[![codecov](https://codecov.io/gh/dblock/ruby-link-checker/graph/badge.svg)](https://codecov.io/gh/dblock/ruby-link-checker)

A fast Ruby link checker with support for multiple HTTP libraries. Does not parse documents, just checks links. Fast. Anecdotal benchmarking on a M1 mac and T1 Internet yields ~50 URLs per second with `LinkChecker::Typhoeus::Hydra`.

## Table of Contents

- [Usage](#usage)
  - [Dependencies](#dependencies)
  - [Basic Usage](#basic-usage)
  - [Passing Options](#passing-options)
  - [Checkers](#checkers)
    - [LinkChecker::Typhoeus::Hydra](#linkcheckertyphoeushydra)
    - [LinkChecker::Async::HTTP](#linkcheckerasynchttp)
    - [LinkChecker::Net::HTTP](#linkcheckernethttp)
  - [Options](#options)
    - [Retries](#retries)
    - [Redirects](#redirects)
    - [Meta Refresh](#meta-refresh)
    - [Fragments](#fragments)
    - [URL Rewrites](#url-rewrites)
    - [Retry After](#retry-after)
    - [Retry Policy](#retry-policy)
    - [Rate Limits](#rate-limits)
    - [Blocked Results](#blocked-results)
    - [Per-Host Limits](#per-host-limits)
    - [Results](#results)
    - [Methods](#methods)
    - [Deduplication](#deduplication)
    - [Caching](#caching)
    - [Logger](#logger)
    - [User-Agent](#user-agent)
    - [Headers](#headers)
  - [Global Configuration](#global-configuration)
  - [Callbacks and Events](#callbacks-and-events)
- [Benchmarks](#benchmarks)
- [Contributing](#contributing)
- [Copyright and License](#copyright-and-license)

## Usage

### Dependencies

The [`LinkChecker::Typhoeus::Hydra`](lib/ruby-link-checker/typhoeus/hydra/checker.rb) link checker is recommended. 

Add `typhoeus` and `ruby-link-checker` to your `Gemfile` and run `bundle install`.

```ruby
gem 'typhoeus'
gem 'ruby-link-checker'
```

### Basic Usage

```ruby
require 'typhoeus'
require 'ruby-link-checker'

# create a new checker instance
checker = LinkChecker::Typhoeus::Hydra::Checker.new

# queue URLs to check
links = [...]
links.each do |url|
  checker.check url
end

# run the checks
checker.run

# display buckets of results
checker.results.each_pair do |bucket, results|
  puts "#{bucket}: #{results.size}"
end
```

### Passing Options

You can pipe custom options through `check` and retrieve them in events as follows.

```ruby
checker.check 'https://www.example.org', { location: 'page.html' }

checker.on :success do |result|
  result.options # contains { location: 'page.html' }
end
```

### Checkers

#### [LinkChecker::Typhoeus::Hydra](lib/ruby-link-checker/typhoeus/hydra/checker.rb)

Fast link checker that uses [Typhoeus](https://typhoeus.github.io/). 

```ruby
require 'typhoeus'
require 'ruby-link-checker'

# create a new instance of a checker
checker = LinkChecker::Typhoeus::Hydra::Checker.new(
  hydra: {
    # lower than the Typhoeus default of 200, seems to start breaking around 50+
    max_concurrency: 25
  }
)

# log requests and response codes
checker.logger.level = Logger::INFO

links = [...] # array of URLs
links.each do |url|
  checker.check url
end

# examine failures and errors as they come
checker.on :error, :failure do |result|
  puts "FAIL: #{result}"
end    

# execute Hydra#run, will block until all requests have completed
checker.run

# examine results
checker.results.each_pair do |bucket, results|
  puts "#{bucket}: #{results.size}"
end
```

You can pass `Typhoeus` timeout options into a new instance of a checker, or configure timeouts globally.

```ruby
LinkChecker::Typhoeus::Hydra.configure do |config|
  config.timeout = 5
  config.connecttimeout = 10
end
```

#### [LinkChecker::Async::HTTP](lib/ruby-link-checker/async/http/checker.rb)

Fast, concurrent link checker that uses [async-http](https://github.com/socketry/async-http).

```ruby
require 'async'
require 'async/http'
require 'ruby-link-checker'

# create a new instance of a checker
checker = LinkChecker::Async::HTTP::Checker.new

# log requests and response codes
checker.logger.level = Logger::INFO

links = [...] # array of URLs
links.each do |url|
  checker.check url
end

# examine failures and errors as they come
checker.on :error, :failure do |result|
  puts "FAIL: #{result}"
end

# runs all queued checks concurrently, will block until all requests have completed
checker.run

# examine results
checker.results.each_pair do |bucket, results|
  puts "#{bucket}: #{results.size}"
end
```

You can pass `Async::HTTP` timeout options into a new instance of a checker, or configure timeouts globally.

```ruby
LinkChecker::Async::HTTP.configure do |config|
  config.read_timeout = 5
  config.open_timeout = 10
end
```

You can also force a specific HTTP protocol version, `:http1` or `:http2`, per instance or globally. By default, `async-http` negotiates the protocol version with the server.

```ruby
LinkChecker::Async::HTTP.configure do |config|
  config.protocol = :http2
end
```

Async::HTTP reuses connection-pooling clients per scheme/host/port. Its default concurrency is unlimited; set `max_concurrency` to bound active requests without counting delayed retries against that limit.

```ruby
checker = LinkChecker::Async::HTTP::Checker.new(max_concurrency: 25)
```

#### [LinkChecker::Net::HTTP](lib/ruby-link-checker/net/http/checker.rb)

Slow, sequential checker. It checks each link when it's submitted; call `checker.run` afterwards to finish the run, for example to [prune the cache](#caching).

```ruby
require 'net/http'
require 'ruby-link-checker'

# create a new instance of a checker
checker = LinkChecker::Net::HTTP::Checker.new

# log requests and response codes
checker.logger.level = Logger::INFO

links = [...] # array of URLs
links.each do |url|
  checker.check url
end

# examine results
checker.results.each_pair do |bucket, results|
  puts "#{bucket}: #{results.size}"
end
```

You can pass `Net::HTTP` timeout options into a new instance of a checker, or configure timeouts globally.

```ruby
LinkChecker::Net::HTTP.configure do |config|
  config.read_timeout = 5
  config.open_timeout = 10
end
```

### Options

#### Retries

By default link checkers only retry [rate-limited responses](#rate-limits). Set `retries` to enable retries for transient connection errors/timeouts and HTTP statuses 408, 425, 429, 500, 502, 503, and 504. Permanent HTTP failures and invalid URLs are not retried. HEAD-to-GET fallback still applies independently of the retry policy. The retry budget is shared across methods: with `retries: 2`, repeated transient failures produce `HEAD`, `HEAD`, `HEAD`, then `GET`.

```ruby
checker = LinkChecker::Net::HTTP::Checker.new(retries: 1)
```

#### Redirects

Checkers follow up to 20 redirects per attempt, including [meta refreshes](#meta-refresh), and detect redirect loops. Relative redirects are resolved against the current response URL. Set `max_redirects` to change the limit, or use `0` to disable redirects.

```ruby
checker = LinkChecker::Typhoeus::Hydra::Checker.new(max_redirects: 10)
```

Final results expose the redirect hops that led to them as `result.redirects`, oldest first, each a `LinkChecker::Redirect` with the responding `uri`, its status `code`, the resolved target `to`, and `permanent?` for 301 and 308. Use `result.permanent_redirect?` to suggest updating links that moved permanently. Only the hops of the final attempt are included: when `HEAD` fails after redirects and `GET` is tried, `redirects` lists the `GET` hops. Redirect loop and limit errors include the hops that led to them.

```ruby
checker.on :success do |result|
  puts "#{result.uri} moved permanently to #{result.result_uri}" if result.permanent_redirect?
end
```

#### Meta Refresh

Pages can redirect with `<meta http-equiv="refresh" content="0; url=/new">` instead of an HTTP redirect. Checkers follow the first valid refresh of an HTML page whose body they read, whatever its delay, and ignore refreshes without a URL, which reload the page itself. The `content` attribute is parsed as in browsers, so `5, URL='/new'` and `0; /new` also redirect. Refreshes inside `<noscript>`, which browsers that run scripts ignore, aren't followed.

Bodies are only read for `GET` requests, such as links whose [fragment](#fragments) is checked, or a `GET` that follows a failed `HEAD`. Set `follow_meta_refresh: true` to request every link with `GET` instead of `HEAD` and read its page, so that every refresh is followed.

```ruby
checker = LinkChecker::Net::HTTP::Checker.new(follow_meta_refresh: true)
checker.check('https://www.example.org/old') # follows a meta refresh to /new
```

A refresh counts as a redirect for `max_redirects` and loop detection, and appears in `result.redirects` as a hop whose `code` is `nil` and whose `meta_refresh?` is `true`; it's never `permanent?`. A refresh to a URL that isn't valid HTTP(S), such as `mailto:`, fails with the page's status code: `result.invalid_meta_refresh?` is `true`, `result.invalid_meta_refresh` is the URL as written, and `result.reason` is `Invalid meta refresh URL (HTTP 200)`.

#### Fragments

Checkers verify that the page of a link with a `#fragment` contains its target, an element with that `id` or an `<a>` element with that `name`. Links to a missing fragment fail with the page's status code: `result.missing_fragment?` is `true`, `result.missing_fragment` is the fragment without `#`, and `result.reason` is, for example, `Missing fragment #install (HTTP 200)`. They publish `:failure` and are collected in `results[:failure]`.

```ruby
checker = LinkChecker::Net::HTTP::Checker.new
checker.on :failure do |result|
  puts "#{result.uri} has no ##{result.missing_fragment}" if result.missing_fragment?
end
checker.check('https://github.com/dblock/ruby-link-checker#usage') # passes
checker.check('https://github.com/dblock/ruby-link-checker#nope') # fails
```

Fragments are percent-decoded before they are compared, so `#caf%C3%A9` matches `id="café"`. On GitHub, links to the headings of rendered Markdown, such as `#usage`, match the `user-content-usage` ids that GitHub gives them. Empty fragments, `#top`, and [text fragments](https://developer.mozilla.org/en-US/docs/Web/URI/Reference/Fragment/Text_fragments) such as `#:~:text=install` always pass; in `#install:~:text=gem`, only `install` is checked. Pages that aren't HTML (`text/html` or `application/xhtml+xml`), such as a PDF linked with `#page=3`, pass without checking. When a redirect's `Location` has its own fragment, it replaces the submitted one, as in browsers; otherwise the submitted fragment is checked on the final page.

Checking a fragment needs the page, so links with a fragment are requested with `GET` instead of `HEAD`, and the whole body is read. With `methods: %w[HEAD]`, fragments can't be checked and pass. Bodies are only scanned for start tags, without running JavaScript.

Pages whose anchors are added by JavaScript, such as single-page apps, can be skipped with `fragments_to_skip`, a Hash of URL patterns to fragment patterns. Each pattern is a String that must match exactly or a Regexp. The URL is compared without its fragment, and the fragment both decoded and as written. By default, `fragments_to_skip` skips GitHub's source line anchors, such as `https://github.com/dblock/ruby-link-checker/blob/main/README.md#L10`, which are only rendered with JavaScript. Matching links are checked as if they had no fragment, with `HEAD`.

```ruby
checker = LinkChecker::Net::HTTP::Checker.new(
  fragments_to_skip: LinkChecker::Config::DEFAULT_FRAGMENTS_TO_SKIP.merge(
    %r{\Ahttps://app\.example\.com/} => /./,
    'https://www.example.org/docs' => 'settings'
  )
)
```

Set `check_fragments: false` to check links without their fragments.

```ruby
checker = LinkChecker::Net::HTTP::Checker.new(check_fragments: false)
```

#### URL Rewrites

Some sites block link checkers or render their pages with scripts, but serve the same content from an API. Set `url_rewrites` to a list of rules that check another URL in place of a link. The first rule that matches a link rewrites it, and links that no rule matches are checked as usual. Rewrites are off by default.

`LinkChecker::UrlRewrites::NPM` checks npm packages with the npm registry, which, unlike `www.npmjs.com`, doesn't answer link checkers with a challenge. It rewrites `https://www.npmjs.com/package/<name>` and `https://www.npmjs.com/<name>`, including scoped packages such as `@eslint/js`, to `https://registry.npmjs.org/<name>`, and an npm trends comparison such as `https://npmtrends.com/eslint-vs-prettier` to the registry URL of every package it compares.

```ruby
checker = LinkChecker::Net::HTTP::Checker.new(url_rewrites: [LinkChecker::UrlRewrites::NPM])
checker.check('https://www.npmjs.com/package/eslint') # checks https://registry.npmjs.org/eslint
```

A rule is a hash with a `match` regular expression and a `to` replacement, which are passed to `String#sub` on the link, so `to` can refer to the groups of `match` with `\1` or `\k<name>`. Optional `headers` are sent to the host of the rewritten URL, but not to the hosts that it redirects to, and `fallback: true` checks the link itself when the rewritten URL doesn't succeed.

```ruby
checker = LinkChecker::Net::HTTP::Checker.new(
  url_rewrites: [
    {
      match: %r{\Ahttps://www\.example\.org/wiki/(.+)\z},
      to: 'https://api.example.org/pages/\\1',
      headers: { 'Accept' => 'application/json' },
      fallback: true
    }
  ]
)
```

A rule can also be any object that responds to `call`, such as a lambda. It's called with the link's `URI` and returns `nil` to leave the link alone, a URL, a list of URLs, or `[url, headers]` pairs. Rewritten URLs must be absolute HTTP(S) URLs, otherwise `check` raises an `ArgumentError`.

```ruby
mirror = ->(uri) { "https://mirror.example.org#{uri.path}" if uri.host == 'www.example.org' }
checker = LinkChecker::Net::HTTP::Checker.new(url_rewrites: [mirror])
```

A link with several rewritten URLs succeeds when they all succeed, otherwise its result is that of the first one that doesn't. Results and events report the submitted link as `result.uri` and the options passed to `check`, while `result.result_uri`, `result.code`, and `result.redirects` come from the reported rewritten URL, or from the link itself after a fallback, and `result.rewritten_uris` lists every rewritten URL. Rewritten URLs are [deduplicated](#deduplication) and [cached](#caching) like any other link, so links that rewrite to the same URL are checked once.

#### Retry After

Set `retry_after` to a minimum delay in seconds (default `0`). Optional `retry_backoff` multiplies that delay on successive retries (default `1`), and `retry_jitter` adds a random fraction between `0` and the configured value (default `0`, maximum `1`). All delays are capped by `max_retry_delay` (default `60` seconds).

```ruby
checker = LinkChecker::Typhoeus::Hydra::Checker.new(
  retries: 2,
  retry_after: 1,
  retry_backoff: 2,
  retry_jitter: 0.1,
  respect_retry_after: true,
  max_retry_delay: 60
)
```

With `respect_retry_after: true` (default `false`), HTTP `Retry-After` delta-seconds and dates provide a minimum delay, subject to the same cap. Invalid or past dates are ignored. Async delays yield without blocking other requests. Hydra queues delayed retries after the active batch drains, so actual delays can exceed the configured minimum without blocking completion callbacks. Delays apply to retries, not ordinary HEAD-to-GET fallback.

#### Retry Policy

Customize `retry_status_codes` to choose retryable HTTP statuses. Set it to `nil` to restore the previous behavior of retrying every failure and error, including malformed URLs and programming errors.

```ruby
checker = LinkChecker::Net::HTTP::Checker.new(retries: 1, retry_status_codes: [429, 503])
```

#### Rate Limits

Rate-limited responses (429 Too Many Requests) are retried with exponential backoff per host, on their own budget, independently of `retries`. A rate-limited response pauses every later request to the same host, not just the retried one, for `rate_limit_backoff` seconds (default `1`), doubling with each further rate-limited response from that host (1s, 2s, 4s, ...). A `Retry-After` header that asks for longer is honored, and every pause is capped at `max_rate_limit_delay` seconds (default `30`). Rate-limited responses that arrive while the host is already paused, such as the rest of a burst, don't increase the backoff, and any response from the host that isn't rate limited resets it.

Each link is retried up to `rate_limit_retries` times (default `2`) when rate limited. After that, the general [retry policy](#retry-policy) applies, and a link that's still rate limited is reported as [blocked](#blocked-results) (or failed if 429 isn't in `blocked_status_codes`). Set `rate_limit_retries: 0` to disable rate limit backoff entirely.

```ruby
checker = LinkChecker::Typhoeus::Hydra::Checker.new(
  rate_limit_retries: 3,
  rate_limit_backoff: 2,
  max_rate_limit_delay: 60,
  rate_limit_status_codes: [429, 503]
)
```

Use `rate_limit_status_codes` (default `[429]`) to treat other statuses, such as 503, as rate limits. Pauses use the same per-host scheduling as [per-host limits](#per-host-limits): Hydra holds back requests to a paused host until the active batch drains, but can't recall requests it already started, so combine rate limit backoff with `max_concurrency_per_host` to keep bursts small. Rate limit retries publish `:retry` like other retries.

#### Blocked Results

Bot protection often answers automated requests with 401, 403, 429, or a non-standard status, such as LinkedIn's 999, even though the page exists. By default, checkers report links with those final status codes as blocked (unverified) instead of failed. Customize `blocked_status_codes` (default `[401, 403, 429, 999]`) to choose the statuses, or set it to `[]` to report them as failures, as versions before 0.6.0 did.

```ruby
checker = LinkChecker::Typhoeus::Hydra::Checker.new(
  blocked_status_codes: [403, 999]
)

checker.on :blocked do |result|
  puts "UNVERIFIED: #{result}" # result.blocked? == true, result.failure? == false
end
```

A link is blocked when its final result, after retries, redirects, and the `HEAD` to `GET` fallback, has one of those status codes. Blocked results publish `:blocked` instead of `:failure` and are collected in `results[:blocked]`. Retries still apply first, so a 429 that is in `retry_status_codes` is retried before being reported as blocked. Errors, such as timeouts, are never blocked. Blocked results are only cached with a [`blocked_ttl`](#caching).

By default, `detect_challenges` also reports non-successful responses that carry a known bot challenge as blocked, whatever their status code. Combined with a narrower `blocked_status_codes`, such as `[]`, this lets an ordinary 403 remain a failure while a challenged one is blocked. Challenge detection currently recognizes Cloudflare's [`cf-mitigated: challenge`](https://developers.cloudflare.com/cloudflare-challenges/challenge-types/challenge-pages/detect-response/) response header. Set `detect_challenges: false` to report challenged responses as failures.

```ruby
checker = LinkChecker::Typhoeus::Hydra::Checker.new(detect_challenges: false)
```

#### Per-Host Limits

Many links to the same host arrive as one burst, which bot protection and rate limits react to. Set `max_concurrency_per_host` to bound the requests in flight to one host (default `nil`, unlimited), and `min_host_interval` to the minimum number of seconds between the starts of consecutive requests to one host (default `0`). Hosts are compared case-insensitively, ignoring scheme and port, and the limits apply to every request, including redirects and retries.

```ruby
checker = LinkChecker::Typhoeus::Hydra::Checker.new(
  max_concurrency_per_host: 2,
  min_host_interval: 0.5
)
```

Limits per host apply in addition to the global `max_concurrency` of `LinkChecker::Async::HTTP` and Hydra's `max_concurrency`. Hydra holds requests per host and hands them to Hydra as slots free up; requests that must wait for `min_host_interval` are handed over once the active batch drains, like delayed retries, so actual intervals can exceed the minimum. `LinkChecker::Net::HTTP` is sequential, so only `min_host_interval` changes its behavior. Neither setting affects [deduplication](#deduplication) or [caching](#caching) identity.

#### Results

By default checkers collect results. 

```ruby
checker = LinkChecker::Net::HTTP::Checker.new
...
checker.run

checker.results # => { error: [...], failure: [...], success: [...], blocked: [...] }
```

You can disable this with `results: false`.

```ruby
checker = LinkChecker::Net::HTTP::Checker.new(results: false)
...
checker.run

checker.results # => nil
```

#### Methods

By default checkers try a `HEAD` request, followed by a `GET` if `HEAD` fails. You can change this behavior by specifying other methods.

The following examples disables `GET` and only makes `HEAD` requests.

```ruby
checker = LinkChecker::Net::HTTP::Checker.new(methods: %w[HEAD])
```

Links whose [fragments](#fragments) are checked, and every link with [`follow_meta_refresh`](#meta-refresh), skip `HEAD` and use the remaining methods.

#### Deduplication

Set `deduplicate: true` to coalesce identical in-flight requests and reuse successful results for the lifetime of the checker. Failures and errors are rechecked after completion. Each submission still receives its own result events and metadata, including events emitted before it joined an in-flight check. Deduplication is disabled by default.

```ruby
checker = LinkChecker::Typhoeus::Hydra::Checker.new(deduplicate: true)
checker.check('https://www.example.org', location: 'one.html')
checker.check('https://www.example.org', location: 'two.html')
checker.run # one check, two sets of result events
```

Identity includes the URL with its query values, but not its `#fragment`, which is never sent to the server, so links that differ only by fragment share one check. Each submission's results still report its own URL, fragment included, and each submission's [fragment](#fragments) is checked against the same page. A `GET` that read the page also answers links without a fragment, but a `HEAD` check of a page doesn't answer links with one, which read the page again. Identity also includes the transport, methods, headers, host headers, user-agent, and request-related settings. Changing those settings prevents reuse. URLs containing user-info credentials bypass deduplication and caching.

#### Caching

Persistent success caching is disabled by default. Enable it with an explicit file path and positive TTL in seconds. Recent successful checks can then be reused across checker instances; failures and errors are never stored.

Add an optional `blocked_ttl` in seconds to also reuse [blocked results](#blocked-results) for a shorter period, so that bot-walled hosts aren't requested on every run but are still rechecked regularly. Blocked results are not cached without it. A cached blocked result is reused only while the checker's `blocked_status_codes` or `detect_challenges` still classify it as blocked; otherwise the link is checked again. Cache hits for blocked results emit `:result`, `:blocked`, and `:complete` with `cached? == true`.

```ruby
checker = LinkChecker::Typhoeus::Hydra::Checker.new(
  blocked_status_codes: [401, 403, 429, 999],
  cache: { file: 'tmp/link-checker/cache.json', ttl: 7 * 24 * 3600, blocked_ttl: 24 * 3600 }
)
``` Cache writes are atomic and locked, and unreadable or malformed files fall back to normal checking.

```ruby
checker = LinkChecker::Typhoeus::Hydra::Checker.new(
  deduplicate: true,
  cache: { file: 'tmp/link-checker/cache.json', ttl: 3600 }
)
```

Each cache hit emits `:result` and `:success` with the new submission's metadata and `cached? == true`. Persistent hits return `LinkChecker::CachedResult` with the HTTP method, status, original/final URIs, redirect hops, and metadata; native request/response objects and headers are not persisted. Successful `GET` entries also store the page's ids and `<a>` names, so that cached pages can answer links to any of their [fragments](#fragments); a cache hit with a missing fragment publishes `:failure` with `cached? == true`. Links with a fragment are checked again when the cached success didn't read the page, such as a `HEAD` success or an entry written by a version before 0.7.0. Results whose final URL or any redirect hop contains user-info credentials are not written. Cache files written by versions before 0.6.0 are ignored and rewritten. Add the cache directory to your ignore rules.

Entries for links that are no longer checked stay in the cache file until they expire. Set `prune: true` to remove every entry that the checker didn't use when `checker.run` finishes, or call `checker.prune_cache!`, which returns the number of entries removed. Pruning is off by default: enable it only when each run checks every link that should stay cached, not for partial runs, such as incremental builds, and not with a cache file shared by checkers that check different links.

```ruby
checker = LinkChecker::Typhoeus::Hydra::Checker.new(
  cache: { file: 'tmp/link-checker/cache.json', ttl: 7 * 24 * 3600, prune: true }
)
```

Caching alone does not coalesce in-flight checks. With deduplication enabled, successful results remain reusable within that checker even after the persistent TTL expires. Cached successes do not replay historical redirect/retry events.

#### Logger

Pass your own logger.

```ruby
checker = LinkChecker::Net::HTTP::Checker.new(logger: Logger.new(STDOUT))
```

#### User-Agent

Pass your own user-agent. Default is `Ruby Link Checker/x.y.z`.

```ruby
checker = LinkChecker::Net::HTTP::Checker.new(user_agent: 'Custom Agent/1.0')
```

#### Headers

Some sites reject or return errors (403, 404) to requests that look like bots. Pass additional headers to mimic a browser.

```ruby
checker = LinkChecker::Net::HTTP::Checker.new(
  headers: {
    'Accept' => 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
    'Accept-Language' => 'en-US,en;q=0.5',
    'DNT' => '1'
  }
)
```

Set `host_headers` to add or replace headers for specific hosts, on top of the global `headers`. Keys are an exact host name (case-insensitive) or a `Regexp` matched against the lower-cased host. Every matching entry applies, in order, and replaces earlier values with the same case-insensitive name, including `User-Agent`.

```ruby
checker = LinkChecker::Typhoeus::Hydra::Checker.new(
  host_headers: {
    'www.npmjs.com' => { 'Accept' => 'text/html' },
    'api.github.com' => { 'Authorization' => "Bearer #{ENV.fetch('GITHUB_TOKEN')}" },
    /(\A|\.)medium\.com\z/ => { 'Cookie' => 'consent=1' }
  }
)
```

Host headers are chosen for each request from that request's own host, including every redirect hop, so a token configured for one host is never sent to a different host that it redirects to. Global `headers` are sent to every host, including redirect targets. The headers sent for a URL, global headers merged with its matching host headers, are part of its [deduplication](#deduplication) and [caching](#caching) identity: the cache file stores a hash of them, not the values themselves. Changing the host headers of one host only invalidates cached results for the URLs on the hosts it matches.

### Global Configuration

All options can also be configured globally.

```ruby
LinkChecker.configure do |config|
  config.user_agent = 'Custom Agent/1.0'
  config.headers = { 'DNT' => '1' }
  config.methods = ['HEAD', 'GET']
  config.logger = ::Logger.new(STDOUT)
end
```

### Callbacks and Events

Events enable processing of results as they become available.

```ruby
checker.on :complete do |result|
  puts result # the final result of each link
end

checker.on :error, :failure do |result|
  puts result # error or failure
end
```

Some events fire once per attempt, others fire once per link with its final result. Subscribe to `:complete`, or to the outcome events, to report links: `:result` also fires for each redirect hop and for a failed `HEAD` that is followed by a `GET`, so treating every `:result` that isn't a success as a broken link reports redirects and fallbacks as broken.

| Event     | Fires                  | Description                                                              |
|-----------|------------------------|--------------------------------------------------------------------------|
| :result   | Once per attempt       | A new response or error, including redirects and attempts that are retried or followed by another method. |
| :redirect | Once per redirect hop  | A redirect response that is being followed.                              |
| :retry    | Once per retry         | A request is being retried on failure or error.                          |
| :success  | Once per link (final)  | A valid URL, usually a 2xx response from the server.                     |
| :failure  | Once per link (final)  | A failed URL, usually a 4xx or a 5xx response from the server.           |
| :blocked  | Once per link (final)  | A URL blocked by bot protection, see [Blocked Results](#blocked-results). |
| :error    | Once per link (final)  | An error, such as an invalid URL or a network timeout.                   |
| :complete | Once per link (final)  | The final result, after the outcome event, whatever the outcome.         |

Exactly one of `:success`, `:failure`, `:blocked`, or `:error` fires for each checked link, followed by `:complete` with the same result. For example, checking a URL that redirects once to a page that answers `HEAD` with 405 and `GET` with 200 publishes the following events, in order.

| Event     | Method | Code |
|-----------|--------|------|
| :result   | HEAD   | 301  |
| :redirect | HEAD   | 301  |
| :result   | HEAD   | 405  |
| :result   | GET    | 301  |
| :redirect | GET    | 301  |
| :result   | GET    | 200  |
| :success  | GET    | 200  |
| :complete | GET    | 200  |

Cache hits publish `:result`, `:success`, and `:complete`. With [deduplication](#deduplication), every submission of a URL receives its own copy of each event.

Events are called with results, which contain the following properties.

| Property          | Description                                                     |
|-------------------|-----------------------------------------------------------------|
| :url              | The original URL before redirects.                              |
| :result_url       | The last URL, different from `url` in case of redirects.        |
| :method           | The result HTTP method.                                         |
| :code             | HTTP error code.                                                |
| :request_headers  | Request headers.                                                |
| :redirect_to      | A redirect URL in case of redirects.                            |
| :error            | A raised error in case of errors.                               |
| :error_type       | `:timeout`, `:connection`, or `:other` for errors; otherwise `nil`. |
| :response_headers | Response headers, accessible using `[]`.                        |
| :cached?          | Whether this result was reused from a successful check.         |
| :blocked?         | Whether this final result was reported as blocked.              |
| :redirects        | The redirect hops that led to this result, see [Redirects](#redirects). |
| :permanent_redirect? | Whether any of those hops was a permanent redirect (301 or 308). |

| :outcome          | `:success`, `:failure`, `:blocked`, or `:error` for a final result, `:redirect` for a redirect hop. |
| :reason           | A stable explanation of the outcome, see below.                  |
| :to_h             | A serializable summary of the result, see below.                 |

`result.reason` is one of `HTTP <status>` (such as `HTTP 404` or `HTTP 403`), `<name> challenge (HTTP <status>)` for an unsuccessful response that carries a known bot challenge (such as `Cloudflare challenge (HTTP 403)`), `Timeout`, `Connection error`, `Missing fragment #<fragment> (HTTP <status>)` for a page without the link's [fragment](#fragments), `Invalid meta refresh URL (HTTP <status>)` for a page whose [meta refresh](#meta-refresh) isn't a valid URL, `Redirect loop`, `Too many redirects`, `Invalid URL`, or `Error (<class name>)` for other errors.

`result.to_h` returns a hash with the `url`, `result_url`, `method`, `code` (an integer, or `nil` for errors), `outcome`, `reason`, `redirects` (each with `url`, `code`, and `to`), `permanent_redirect`, `blocked`, `challenge` (the name of a detected bot challenge, such as `Cloudflare`, or `nil`), `cached`, `error` (the error message), `error_type`, `missing_fragment` (see [Fragments](#fragments)), `rewritten_urls` (see [URL Rewrites](#url-rewrites)), and the `options` passed to `check`. It's suitable for JSON reports when those options are.

```ruby
checker.on :complete do |result|
  puts JSON.generate(result.to_h) unless result.success?
end
```

See [result.rb](lib/ruby-link-checker/result.rb) for more details.

## Benchmarks

See [benchmarks/check.rb](benchmarks/check.rb) for a script comparing the performance of the three checkers (`LinkChecker::Net::HTTP`, `LinkChecker::Typhoeus::Hydra`, and `LinkChecker::Async::HTTP`) against a fixed set of URLs.

```
bundle exec ruby -Ilib benchmarks/check.rb
```

See [benchmarks/html.rb](benchmarks/html.rb) for a script that measures scanning pages for [fragments](#fragments) and [meta refreshes](#meta-refresh) without network requests.

```
bundle exec ruby -Ilib benchmarks/html.rb
```

Anecdotal results show `LinkChecker::Async::HTTP` using significantly less CPU time than `LinkChecker::Typhoeus::Hydra` (both concurrent checkers), while wall-clock time is comparable between the two and depends on timeouts and the responsiveness of the URLs being checked. `LinkChecker::Net::HTTP` checks links sequentially and is significantly slower in wall-clock time for large batches of URLs; it's commented out by default in the script.

## Contributing

You're encouraged to contribute to ruby-link-checker. See [CONTRIBUTING](CONTRIBUTING.md) for details, [CHANGELOG](CHANGELOG.md) for changes, [UPGRADING](UPGRADING.md) for upgrade instructions, and [RELEASING](RELEASING.md) for how releases are made.

## Copyright and License

Copyright (c) Daniel Doubrovkine and [Contributors](CHANGELOG.md).

This project is licensed under the [MIT License](LICENSE.md).
