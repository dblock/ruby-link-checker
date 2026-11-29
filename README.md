<img alt="ruby-link-checker" src="assets/logo.svg" width="128">

Fast Ruby Link Checker
======================

[![Gem Version](http://img.shields.io/gem/v/ruby-link-checker.svg)](http://badge.fury.io/rb/ruby-link-checker)
[![Build Status](https://github.com/dblock/ruby-link-checker/actions/workflows/test.yml/badge.svg?branch=main)](https://github.com/dblock/ruby-link-checker/actions/workflows/test.yml)
[![Coverage Status](https://coveralls.io/repos/github/dblock/ruby-link-checker/badge.svg?branch=main)](https://coveralls.io/github/dblock/ruby-link-checker?branch=main)

A fast Ruby link checker with support for multiple HTTP libraries. It checks that links work, follows redirects and meta refreshes, and verifies `#fragments`. Anecdotal benchmarking on an M1 Mac checks about 50 URLs per second with `LinkChecker::Typhoeus::Hydra`.

## Table of Contents

- [Installation](#installation)
- [Usage](#usage)
  - [Passing Options](#passing-options)
  - [Callbacks and Events](#callbacks-and-events)
  - [Results](#results)
- [Checkers](#checkers)
  - [LinkChecker::Typhoeus::Hydra](#linkcheckertyphoeushydra)
  - [LinkChecker::Async::HTTP](#linkcheckerasynchttp)
  - [LinkChecker::Net::HTTP](#linkcheckernethttp)
- [Configuration](#configuration)
  - [Methods](#methods)
  - [Redirects](#redirects)
  - [Meta Refresh](#meta-refresh)
  - [Fragments](#fragments)
  - [URL Rewrites](#url-rewrites)
  - [Retries](#retries)
  - [Rate Limits](#rate-limits)
  - [Blocked Results](#blocked-results)
  - [Per-Host Limits](#per-host-limits)
  - [Deduplication](#deduplication)
  - [Caching](#caching)
  - [Headers](#headers)
  - [Logger](#logger)
- [Benchmarks](#benchmarks)
- [Contributing](#contributing)
- [Copyright and License](#copyright-and-license)

## Installation

Add `ruby-link-checker` and the HTTP library of a [checker](#checkers) to your `Gemfile`, and run `bundle install`. [`LinkChecker::Typhoeus::Hydra`](#linkcheckertyphoeushydra) is recommended.

```ruby
gem 'typhoeus'
gem 'ruby-link-checker'
```

## Usage

```ruby
require 'typhoeus'
require 'ruby-link-checker'

checker = LinkChecker::Typhoeus::Hydra::Checker.new

links.each do |url|
  checker.check(url)
end

checker.on :failure, :error do |result|
  puts "FAIL: #{result}"
end

checker.run # blocks until every link is checked

checker.results.each_pair do |bucket, results|
  puts "#{bucket}: #{results.size}"
end
```

### Passing Options

Options passed to `check` are returned with every result of that link.

```ruby
checker.check('https://www.example.org', location: 'page.html')

checker.on :success do |result|
  result.options # => { location: 'page.html' }
end
```

### Callbacks and Events

Events publish results as they become available.

```ruby
checker.on :complete do |result|
  puts result # the final result of each link
end
```

Exactly one of `:success`, `:failure`, `:blocked`, or `:error` fires for each link, followed by `:complete` with the same result. Report links from those events: `:result` also fires for every redirect hop and for a failed `HEAD` that is followed by a `GET`, so treating every `:result` that isn't a success as a broken link reports redirects and fallbacks as broken.

| Event     | Fires                 | Description                                                                         |
|-----------|-----------------------|-------------------------------------------------------------------------------------|
| :result   | Once per attempt      | A response or error, including redirects and attempts that are retried or followed by another method. |
| :redirect | Once per redirect hop | A redirect that is being followed.                                                  |
| :retry    | Once per retry        | A request that is being retried.                                                    |
| :success  | Once per link         | A working link, usually a 2xx response.                                             |
| :failure  | Once per link         | A broken link, usually a 4xx or 5xx response.                                       |
| :blocked  | Once per link         | A link blocked by bot protection, see [Blocked Results](#blocked-results).          |
| :error    | Once per link         | An error, such as an invalid URL or a timeout.                                      |
| :complete | Once per link         | The final result, after the outcome event.                                          |

For example, a link that redirects once to a page that answers `HEAD` with 405 and `GET` with 200 publishes these events, in order.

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

### Results

Checkers collect final results by outcome. Pass `results: false` to only publish events.

```ruby
checker.results # => { success: [...], failure: [...], blocked: [...], error: [...] }
```

Results have the following properties. See [result.rb](lib/ruby-link-checker/result.rb) for details.

| Property             | Description                                                                         |
|----------------------|-------------------------------------------------------------------------------------|
| uri                  | The submitted URL.                                                                  |
| result_uri           | The last URL, after redirects.                                                      |
| method               | The HTTP method.                                                                    |
| code                 | The HTTP status code.                                                               |
| request_headers      | The request headers.                                                                |
| response_headers     | The response headers, accessible with `[]`.                                         |
| redirect_to          | The target of a redirect.                                                           |
| redirects            | The redirect hops that led to the result, see [Redirects](#redirects).              |
| permanent_redirect?  | Whether any of those hops was a permanent redirect (301 or 308).                    |
| error                | The error raised, for errors.                                                       |
| error_type           | `:timeout`, `:connection`, or `:other` for errors, otherwise `nil`.                 |
| cached?              | Whether the result was reused from an earlier check.                                |
| blocked?             | Whether the final result is blocked.                                                |
| missing_fragment     | The fragment that the page lacks, see [Fragments](#fragments).                      |
| invalid_meta_refresh | The URL of an invalid meta refresh, see [Meta Refresh](#meta-refresh).              |
| rewritten_uris       | The URLs checked in place of the link, see [URL Rewrites](#url-rewrites).           |
| outcome              | `:success`, `:failure`, `:blocked`, or `:error`, or `:redirect` for a redirect hop. |
| reason               | A stable explanation of the outcome.                                                |
| to_h                 | A serializable summary.                                                             |

`result.reason` is one of the following.

* `HTTP <status>`, such as `HTTP 404`.
* `<name> challenge (HTTP <status>)` for a response with a known bot challenge, such as `Cloudflare challenge (HTTP 403)`.
* `Missing fragment #<fragment> (HTTP <status>)` for a page without the link's [fragment](#fragments).
* `Invalid meta refresh URL (HTTP <status>)` for a page whose [meta refresh](#meta-refresh) isn't a valid URL.
* `Timeout`, `Connection error`, `Redirect loop`, `Too many redirects`, or `Invalid URL`.
* `Error (<class name>)` for other errors.

`result.to_h` returns a hash with `url`, `result_url`, `method`, `code` (`nil` for errors), `outcome`, `reason`, `redirects` (each with `url`, `code`, and `to`), `permanent_redirect`, `blocked`, `challenge` (such as `Cloudflare`, or `nil`), `cached`, `error` (the message), `error_type`, `missing_fragment`, `rewritten_urls`, and the `options` passed to `check`. It's suitable for JSON reports when those options are.

```ruby
checker.on :complete do |result|
  puts JSON.generate(result.to_h) unless result.success?
end
```

## Checkers

### [LinkChecker::Typhoeus::Hydra](lib/ruby-link-checker/typhoeus/hydra/checker.rb)

A concurrent checker that uses [Typhoeus](https://typhoeus.github.io/). `checker.run` checks the queued links and blocks until they're done. Hydra's default `max_concurrency` of 200 tends to cause errors above about 50.

```ruby
require 'typhoeus'
require 'ruby-link-checker'

checker = LinkChecker::Typhoeus::Hydra::Checker.new(hydra: { max_concurrency: 25 }, timeout: 5)
```

Configure timeouts per checker, as above, or for every Hydra checker.

```ruby
LinkChecker::Typhoeus::Hydra.configure do |config|
  config.timeout = 5
  config.connecttimeout = 10
end
```

### [LinkChecker::Async::HTTP](lib/ruby-link-checker/async/http/checker.rb)

A concurrent checker that uses [async-http](https://github.com/socketry/async-http), and reuses a connection pool per scheme, host, and port. `checker.run` checks the queued links and blocks until they're done. Its concurrency is unlimited by default: set `max_concurrency` to bound active requests, which doesn't count delayed retries. Set `protocol` to `:http1` or `:http2` to force a protocol version instead of negotiating it.

```ruby
require 'async'
require 'async/http'
require 'ruby-link-checker'

checker = LinkChecker::Async::HTTP::Checker.new(max_concurrency: 25, protocol: :http2)
```

Configure timeouts and the protocol per checker, or for every Async checker.

```ruby
LinkChecker::Async::HTTP.configure do |config|
  config.read_timeout = 5
  config.open_timeout = 10
  config.protocol = :http1
end
```

### [LinkChecker::Net::HTTP](lib/ruby-link-checker/net/http/checker.rb)

A slow, sequential checker that checks each link when it's submitted. Call `checker.run` afterwards to finish the run, for example to [prune the cache](#caching).

```ruby
require 'net/http'
require 'ruby-link-checker'

checker = LinkChecker::Net::HTTP::Checker.new(read_timeout: 5)
```

Configure timeouts per checker, as above, or for every Net::HTTP checker.

```ruby
LinkChecker::Net::HTTP.configure do |config|
  config.read_timeout = 5
  config.open_timeout = 10
end
```

## Configuration

Pass options to a checker, or configure them for every checker.

```ruby
checker = LinkChecker::Net::HTTP::Checker.new(user_agent: 'Custom Agent/1.0')

LinkChecker.configure do |config|
  config.user_agent = 'Custom Agent/1.0'
  config.methods = %w[HEAD GET]
end
```

### Methods

Checkers request each link with `HEAD`, then with `GET` if `HEAD` fails. Set `methods` to change that, for example to `%w[HEAD]` to never send `GET`. Links whose [fragments](#fragments) are checked, and every link with [`follow_meta_refresh`](#meta-refresh), skip `HEAD`.

```ruby
checker = LinkChecker::Net::HTTP::Checker.new(methods: %w[HEAD])
```

### Redirects

Checkers follow up to 20 redirects per attempt, including [meta refreshes](#meta-refresh), resolve relative redirects against the current URL, and detect redirect loops. Set `max_redirects` to change the limit, or to `0` to not follow redirects.

```ruby
checker = LinkChecker::Typhoeus::Hydra::Checker.new(max_redirects: 10)
```

`result.redirects` lists the hops of the final attempt, oldest first, as `LinkChecker::Redirect` objects with the responding `uri`, its status `code`, the target `to`, and `permanent?` for 301 and 308. When `HEAD` fails after redirects and `GET` is tried, it lists the `GET` hops. Redirect loop and limit errors include the hops that led to them. Use `result.permanent_redirect?` to find links to update.

```ruby
checker.on :success do |result|
  puts "#{result.uri} moved permanently to #{result.result_uri}" if result.permanent_redirect?
end
```

### Meta Refresh

Pages can redirect with `<meta http-equiv="refresh" content="0; url=/new">` instead of an HTTP redirect. Checkers follow the first valid refresh of an HTML page whose body they read, whatever its delay, and parse `content` as browsers do, so `5, URL='/new'` and `0; /new` also redirect. They ignore refreshes without a URL, which reload the page, and refreshes inside `<noscript>`.

Checkers only read the body of `GET` responses, such as those of links with a [fragment](#fragments) or of a `GET` after a failed `HEAD`. Set `follow_meta_refresh: true` to request every link with `GET`, so that every refresh is followed.

```ruby
checker = LinkChecker::Net::HTTP::Checker.new(follow_meta_refresh: true)
checker.check('https://www.example.org/old') # follows a meta refresh to /new
```

A refresh counts as a redirect for `max_redirects` and loop detection, and appears in `result.redirects` with a `nil` `code` and `meta_refresh? == true`; it's never `permanent?`. A refresh to a URL that isn't valid HTTP(S), such as `mailto:`, fails with the page's status: `result.invalid_meta_refresh?` is `true`, `result.invalid_meta_refresh` is the URL as written, and `result.reason` is, for example, `Invalid meta refresh URL (HTTP 200)`.

### Fragments

Checkers verify that the page of a link with a `#fragment` has an element with that `id`, or an `<a>` element with that `name`, so such links are requested with `GET` instead of `HEAD`. A link to a missing fragment fails with the page's status: `result.missing_fragment?` is `true`, `result.missing_fragment` is the fragment without `#`, and `result.reason` is, for example, `Missing fragment #install (HTTP 200)`.

```ruby
checker = LinkChecker::Net::HTTP::Checker.new
checker.on :failure do |result|
  puts "#{result.uri} has no ##{result.missing_fragment}" if result.missing_fragment?
end
checker.check('https://github.com/dblock/ruby-link-checker#usage') # passes
checker.check('https://github.com/dblock/ruby-link-checker#nope') # fails
```

Fragments are percent-decoded, so `#caf%C3%A9` matches `id="café"`, and links to GitHub's rendered Markdown headings, such as `#usage`, match its `user-content-usage` ids. The fragment is checked on the final page after redirects, unless a redirect `Location` has its own fragment, which replaces the submitted one, as in browsers. Pages are scanned for start tags without running JavaScript. The following links pass without checking their fragment.

* Empty fragments and `#top`.
* [Text fragments](https://developer.mozilla.org/en-US/docs/Web/URI/Reference/Fragment/Text_fragments), such as `#:~:text=install`; in `#install:~:text=gem`, `install` is checked.
* Pages that aren't `text/html` or `application/xhtml+xml`, such as a PDF linked with `#page=3`.
* Every link with `methods: %w[HEAD]`.

Set `fragments_to_skip` to skip the anchors that JavaScript adds, such as those of single-page apps. It's a Hash of URL patterns to fragment patterns, each a String that must match exactly or a Regexp. URLs are matched without their fragment, and fragments both decoded and as written. Skipped links are checked with `HEAD`, as if they had no fragment. By default, it skips GitHub's source line anchors, such as `https://github.com/dblock/ruby-link-checker/blob/main/README.md#L10`, which only JavaScript renders.

```ruby
checker = LinkChecker::Net::HTTP::Checker.new(
  fragments_to_skip: LinkChecker::Config::DEFAULT_FRAGMENTS_TO_SKIP.merge(
    %r{\Ahttps://app\.example\.com/} => /./,
    'https://www.example.org/docs' => 'settings'
  )
)
```

Set `check_fragments: false` to ignore fragments.

```ruby
checker = LinkChecker::Net::HTTP::Checker.new(check_fragments: false)
```

### URL Rewrites

Set `url_rewrites` to check other URLs in place of links, such as the API of a site that blocks link checkers. The first rule that matches a link rewrites it, and other links are checked as usual. Rewrites are off by default.

`LinkChecker::UrlRewrites::NPM` checks npm packages with the npm registry, which, unlike `www.npmjs.com`, doesn't challenge link checkers. It rewrites `https://www.npmjs.com/package/<name>` and `https://www.npmjs.com/<name>`, including scoped packages such as `@eslint/js`, to `https://registry.npmjs.org/<name>`, and npm trends comparisons, such as `https://npmtrends.com/eslint-vs-prettier`, to every package that they compare.

```ruby
checker = LinkChecker::Net::HTTP::Checker.new(url_rewrites: [LinkChecker::UrlRewrites::NPM])
checker.check('https://www.npmjs.com/package/eslint') # checks https://registry.npmjs.org/eslint
```

A rule is a Hash whose `match` Regexp and `to` replacement are passed to `String#sub`, so `to` can refer to groups with `\1` or `\k<name>`. Optional `headers` are sent to the host of the rewritten URL, but not to the hosts that it redirects to, and `fallback: true` checks the link itself when the rewritten URL doesn't succeed.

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

A rule can also be an object that responds to `call`, such as a lambda. It receives the link's `URI`, and returns `nil` to leave the link alone, a URL, a list of URLs, or `[url, headers]` pairs. `check` raises an `ArgumentError` for rewrites that aren't absolute HTTP(S) URLs.

```ruby
mirror = ->(uri) { "https://mirror.example.org#{uri.path}" if uri.host == 'www.example.org' }
checker = LinkChecker::Net::HTTP::Checker.new(url_rewrites: [mirror])
```

A link rewritten to several URLs succeeds when all of them succeed, and otherwise reports the first one that doesn't. Results keep the submitted link as `result.uri`, with its options, and list every rewritten URL in `result.rewritten_uris`; `result_uri`, `code`, and `redirects` come from the reported URL, or from the link itself after a fallback. Rewritten URLs are [deduplicated](#deduplication) and [cached](#caching) like other links.

### Retries

By default, checkers only retry [rate-limited responses](#rate-limits). Set `retries` to also retry timeouts, connection errors, and HTTP 408, 425, 429, 500, 502, 503, and 504. Other failures and invalid URLs aren't retried. The `HEAD` to `GET` fallback is independent of retries, which are counted per link: with `retries: 2`, repeated transient failures send `HEAD`, `HEAD`, `HEAD`, then `GET`. Set `retry_status_codes` to choose the retried statuses, or to `nil` to retry every failure and error, including invalid URLs and programming errors.

Retries wait `retry_after` seconds (default `0`), multiplied by `retry_backoff` (default `1`) for each further retry, plus a random fraction of up to `retry_jitter` (default `0`, maximum `1`), and at most `max_retry_delay` seconds (default `60`). With `respect_retry_after: true` (default `false`), a `Retry-After` header, in seconds or as a date, sets a minimum delay with the same cap; invalid and past dates are ignored.

```ruby
checker = LinkChecker::Typhoeus::Hydra::Checker.new(
  retries: 2,
  retry_status_codes: [429, 503],
  retry_after: 1,
  retry_backoff: 2,
  retry_jitter: 0.1,
  respect_retry_after: true,
  max_retry_delay: 60
)
```

Async checkers wait without blocking other requests. Hydra starts delayed retries after its active batch drains, so delays can be longer than configured. The `HEAD` to `GET` fallback isn't delayed.

### Rate Limits

Rate-limited responses (429) are retried with exponential backoff per host, independently of `retries`. Each one pauses every later request to that host for `rate_limit_backoff` seconds (default `1`), doubling with each further rate-limited response (1s, 2s, 4s, ...), or longer when `Retry-After` asks for it, and at most `max_rate_limit_delay` seconds (default `30`). Rate-limited responses that arrive during a pause, such as the rest of a burst, don't increase the backoff, and any other response from the host resets it.

Each link is retried up to `rate_limit_retries` times (default `2`), then the [retry policy](#retries) applies, and a link that's still rate limited is [blocked](#blocked-results), or failed if 429 isn't in `blocked_status_codes`. Set `rate_limit_retries: 0` to disable rate limit backoff, and `rate_limit_status_codes` (default `[429]`) to treat other statuses, such as 503, as rate limits. Rate limit retries publish `:retry`.

```ruby
checker = LinkChecker::Typhoeus::Hydra::Checker.new(
  rate_limit_retries: 3,
  rate_limit_backoff: 2,
  max_rate_limit_delay: 60,
  rate_limit_status_codes: [429, 503]
)
```

Pauses use the scheduling of [per-host limits](#per-host-limits). Hydra holds back requests to a paused host until its active batch drains, but can't recall requests that it already started, so combine backoff with `max_concurrency_per_host` to keep bursts small.

### Blocked Results

Bot protection often answers automated requests with 401, 403, 429, or a non-standard status, such as LinkedIn's 999, although the page exists. Checkers report links whose final status, after retries, redirects, and the `GET` fallback, is in `blocked_status_codes` (default `[401, 403, 429, 999]`) as blocked (unverified) instead of failed. Blocked results publish `:blocked` instead of `:failure`, and are collected in `results[:blocked]`. Errors, such as timeouts, are never blocked. Set `blocked_status_codes: []` to report those statuses as failures, as versions before 0.6.0 did.

```ruby
checker = LinkChecker::Typhoeus::Hydra::Checker.new(blocked_status_codes: [403, 999])

checker.on :blocked do |result|
  puts "UNVERIFIED: #{result}" # result.blocked? == true, result.failure? == false
end
```

With `detect_challenges` (default `true`), unsuccessful responses with a known bot challenge are blocked whatever their status, so with `blocked_status_codes: []`, a plain 403 fails while a challenged one is blocked. It recognizes Cloudflare's [`cf-mitigated: challenge`](https://developers.cloudflare.com/cloudflare-challenges/challenge-types/challenge-pages/detect-response/) header. Set `detect_challenges: false` to report challenges as failures. Blocked results are only cached with a [`blocked_ttl`](#caching).

### Per-Host Limits

Many links to one host arrive as a burst, which bot protection and rate limits react to. Set `max_concurrency_per_host` to bound the requests in flight to one host (default `nil`, unlimited), and `min_host_interval` to the minimum number of seconds between the starts of requests to one host (default `0`). Hosts are compared case-insensitively, ignoring scheme and port, and the limits apply to every request, including redirects and retries.

```ruby
checker = LinkChecker::Typhoeus::Hydra::Checker.new(max_concurrency_per_host: 2, min_host_interval: 0.5)
```

These limits apply on top of the `max_concurrency` of `LinkChecker::Async::HTTP` and Hydra. Hydra checkers hand requests to Hydra as slots free up, and those that wait for `min_host_interval` once the active batch drains, so intervals can be longer than configured. `LinkChecker::Net::HTTP` is sequential, so only `min_host_interval` changes its behavior. Neither limit affects [deduplication](#deduplication) or [caching](#caching).

### Deduplication

Set `deduplicate: true` to share one check between identical links in flight, and to reuse successes for the lifetime of the checker. Failures and errors are checked again. Each submission still receives its own events and options, including events published before it joined. Deduplication is off by default.

```ruby
checker = LinkChecker::Typhoeus::Hydra::Checker.new(deduplicate: true)
checker.check('https://www.example.org', location: 'one.html')
checker.check('https://www.example.org', location: 'two.html')
checker.run # one check, two sets of events
```

Links are identical when their URLs and query values match, along with the transport, methods, headers, host headers, user-agent, and request settings of the checker. The `#fragment`, which isn't sent to servers, isn't compared, so links that only differ by fragment share one check, and each [fragment](#fragments) is checked against the same page. A `GET` that read a page also answers links without a fragment, but a `HEAD` doesn't answer links with one. URLs with user-info credentials are never deduplicated or cached.

### Caching

Set `cache` to a file and a positive `ttl` in seconds to reuse successes across checkers and runs. Failures and errors are never cached. Add a shorter `blocked_ttl` to also reuse [blocked results](#blocked-results), so that bot-walled hosts are still checked regularly, but not on every run; a cached blocked result is only reused while `blocked_status_codes` or `detect_challenges` still block it. Caching is off by default.

```ruby
checker = LinkChecker::Typhoeus::Hydra::Checker.new(
  cache: { file: 'tmp/link-checker/cache.json', ttl: 7 * 24 * 3600, blocked_ttl: 24 * 3600 }
)
```

A cache hit publishes `:result`, `:success` or `:blocked`, and `:complete`, with `cached? == true` and the submission's options, but doesn't replay redirect or retry events. It's a `LinkChecker::CachedResult` with the method, status, submitted and final URLs, and redirect hops, without native requests, responses, or headers. Successful `GET` entries also store the page's anchors, so that a cached page answers links to any of its [fragments](#fragments), and publishes `:failure` for a missing one. Links with a fragment are checked again when the cached success didn't read the page, such as after a `HEAD` or with an entry written before 0.7.0.

Writes are atomic and locked, and unreadable or malformed files fall back to checking links. Results whose URLs contain user-info credentials aren't written. Files written before 0.6.0 are ignored and rewritten. Add the cache directory to your ignore rules. Caching alone doesn't share checks in flight; with `deduplicate: true`, successes also stay reusable within a checker after their TTL expires.

Entries of links that are no longer checked stay in the cache until they expire. Set `prune: true` to remove the entries that a run didn't use when `checker.run` finishes, or call `checker.prune_cache!`, which returns the number of entries removed. Only prune when each run checks every link that should stay cached, not in partial runs, such as incremental builds, or with a cache file shared by checkers of different links.

```ruby
checker = LinkChecker::Typhoeus::Hydra::Checker.new(
  cache: { file: 'tmp/link-checker/cache.json', ttl: 7 * 24 * 3600, prune: true }
)
```

### Headers

Checkers send a `User-Agent` of `Ruby Link Checker/x.y.z`; set `user_agent` to change it. Some sites reject requests that look like bots, so set `headers` to send other headers, such as those of a browser, to every host, including redirect targets.

```ruby
checker = LinkChecker::Net::HTTP::Checker.new(
  user_agent: 'Custom Agent/1.0',
  headers: {
    'Accept' => 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
    'Accept-Language' => 'en-US,en;q=0.5'
  }
)
```

Set `host_headers` to add or replace headers for some hosts. Keys are a host name, compared case-insensitively, or a Regexp matched against the lower-cased host. Every matching entry applies, in order, replacing earlier headers with the same case-insensitive name, including `User-Agent`. Host headers are chosen from the host of each request, including every redirect hop, so a token for one host is never sent to another that it redirects to.

```ruby
checker = LinkChecker::Typhoeus::Hydra::Checker.new(
  host_headers: {
    'api.github.com' => { 'Authorization' => "Bearer #{ENV.fetch('GITHUB_TOKEN')}" },
    /(\A|\.)medium\.com\z/ => { 'Cookie' => 'consent=1' }
  }
)
```

The headers of a URL are part of its [deduplication](#deduplication) and [caching](#caching) identity, so changing the host headers of a host only rechecks the links to that host. The cache file stores a hash of the headers, not their values.

### Logger

Checkers log to `LinkChecker.config.logger`; set `logger` to use another one, and its level to `Logger::INFO` to log every request.

```ruby
checker = LinkChecker::Net::HTTP::Checker.new(logger: Logger.new($stdout))
```

## Benchmarks

[benchmarks/check.rb](benchmarks/check.rb) compares the checkers on a fixed set of URLs, with network requests. [benchmarks/features.rb](benchmarks/features.rb) measures the time per link of each checker with plain links, [fragments](#fragments), [meta refreshes](#meta-refresh), [URL rewrites](#url-rewrites), and [caching](#caching), with WebMock responses instead of network requests, and [benchmarks/html.rb](benchmarks/html.rb) measures scanning pages for fragments and meta refreshes.

```
bundle exec ruby -Ilib benchmarks/check.rb
bundle exec ruby -Ilib benchmarks/features.rb
bundle exec ruby -Ilib benchmarks/html.rb
```

Anecdotally, `LinkChecker::Async::HTTP` uses much less CPU time than `LinkChecker::Typhoeus::Hydra`, while their wall-clock times are similar and depend on timeouts and the responsiveness of the URLs. `LinkChecker::Net::HTTP` is much slower for many URLs, and is commented out in the script.

## Contributing

You're encouraged to contribute to ruby-link-checker. See [CONTRIBUTING](CONTRIBUTING.md) for details, [CHANGELOG](CHANGELOG.md) for changes, [UPGRADING](UPGRADING.md) for upgrade instructions, and [RELEASING](RELEASING.md) for how releases are made.

## Copyright and License

Copyright (c) Daniel Doubrovkine and [Contributors](CHANGELOG.md).

This project is licensed under the [MIT License](LICENSE.md).
