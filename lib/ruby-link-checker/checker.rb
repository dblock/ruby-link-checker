# frozen_string_literal: true

module LinkChecker
  class Checker
    include LinkChecker::Config
    include LinkChecker::Callbacks

    # Events published once per link with its final result.
    OUTCOME_EVENTS = %i[error failure success blocked].freeze

    # Settings that do not change the request or response, excluded from request identity.
    IDENTITY_EXCLUDED_ATTRIBUTES = %i[
      logger cache deduplicate blocked_status_codes detect_challenges max_concurrency_per_host min_host_interval
      rate_limit_retries rate_limit_status_codes rate_limit_backoff max_rate_limit_delay
      check_fragments fragments_to_skip follow_meta_refresh url_rewrites
    ].freeze

    attr_reader :results

    def initialize(options = {})
      LinkChecker::Config::ATTRIBUTES.each do |key|
        send("#{key}=", options.fetch(key) { LinkChecker.config.send(key) })
      end
      raise ArgumentError, "Missing methods." if methods&.none?
      @logger ||= options[:logger] || LinkChecker::Config.logger || LinkChecker::Logger.default
      @results = { error: [], failure: [], success: [], blocked: [] } unless options.key?(:results) && !options[:results]
      @pending = {}
      @successful = {}
      @host_next_start = {}
      @host_backoff = Hash.new(0)
      @cache_store = Cache.new(cache, logger: @logger) if cache
    end

    def task_klass
      @task_klass ||= begin
        module_name = self.class.name.split("::")[...-1].join('::')
        Object.const_get("#{module_name}::Task")
      end
    end

    def check(uri, options = {})
      rewrite = _url_rewrite(uri)
      rewrite ? _check_rewrite(uri, options, rewrite) : _check(uri, options)
    end

    # Request headers for uri: the user-agent, then global headers, then every matching host_headers entry, then the
    # headers of a URL rewrite. Later values replace earlier ones with the same case-insensitive name.
    def request_headers_for(uri, rewrite_headers = {})
      _merge_headers([{ 'User-Agent' => user_agent }, headers] + _matching_host_headers(uri) + [rewrite_headers])
    end

    # Finishes a run. Checkers that queue requests run them first; Net::HTTP checks links as they are submitted.
    def run
      _finish_run
    end

    # Removes cache entries that this checker did not use, returning the number of entries removed.
    def prune_cache!
      @cache_store ? @cache_store.prune! : 0
    end

    # Whether a final, non-successful HTTP result should be reported as blocked rather than failed.
    def blocked_result?(result)
      return false if result.nil? || result.error? || result.success? || result.redirect?
      return true if blocked_status_codes.include?(result.code)

      detect_challenges && result.challenge?
    end

    # The host that per-host limits apply to, or nil when the URI has none.
    def _host_key(uri)
      URI(uri.to_s).host&.downcase
    rescue URI::InvalidURIError
      nil
    end

    # Seconds to wait before the next request to host may start, without reserving it.
    def _host_wait(host)
      return 0 unless host && @host_next_start[host]

      [@host_next_start[host] - _monotonic_time, 0].max
    end

    # Reserves the next start for host, spaced by min_host_interval, and returns the seconds to wait for it.
    def _reserve_host_slot(host)
      return 0 unless host

      wait = _host_wait(host)
      @host_next_start[host] = _monotonic_time + wait + min_host_interval if min_host_interval.positive?
      wait
    end

    # Whether a response should be retried with per-host rate limit backoff.
    def rate_limited?(result)
      rate_limit_retries.positive? && !result.error? && rate_limit_status_codes.include?(result.code)
    end

    # Pauses every request to host after a rate limited result and returns the pause in seconds.
    # The pause doubles with each rate limited response from host, starting at rate_limit_backoff,
    # but rate limited responses that arrive while host is already paused don't escalate it.
    # Retry-After is honored as a minimum, and every pause is capped at max_rate_limit_delay.
    def _rate_limit!(host, result)
      return 0 unless host

      @host_backoff[host] += 1 unless _host_wait(host).positive? && @host_backoff[host].positive?
      delay = rate_limit_backoff * (2**(@host_backoff[host] - 1))
      delay = [delay, result.retry_after_delay].max
      delay = [delay, max_rate_limit_delay].min
      @host_next_start[host] = [@host_next_start[host] || 0, _monotonic_time + delay].max
      logger.info "Rate limited by #{host}, pausing requests for #{delay.round(2)}s"
      delay
    end

    # Resets the backoff of host after a response that isn't rate limited.
    def _rate_limit_reset!(host)
      @host_backoff.delete(host) if host
    end

    private

    # Checks uri, sending rewrite headers, and delivers its events to sink, or publishes them without one.
    def _check(uri, options, headers: {}, sink: nil)
      body = _body_required?(uri)
      return execute_check(uri, options, body: body, headers: headers, sink: sink) unless deduplicate || @cache_store

      key = request_key(uri, headers)
      return execute_check(uri, options, body: body, headers: headers, sink: sink) unless key

      subscriber = [uri.to_s.dup, options, sink]
      # A check that reads the page also answers links that don't need it.
      if deduplicate && (entry = @pending[[key, true]] || (@pending[[key, false]] unless body))
        entry[:subscribers] << subscriber
        entry[:events].each { |event, result| deliver(event, copy_result(result, subscriber), subscriber) }
        return
      end

      cached_result = @successful[key] if deduplicate
      cached_result = nil if body && cached_result && !cached_result.body_checked?
      cached_result ||= @cache_store&.fetch(key, uri)
      if cached_result&.success? && (!body || cached_result.body_checked?)
        @successful[key] ||= cached_result if deduplicate
        return publish_cached(:success, cached_result, subscriber)
      end
      return publish_cached(:blocked, cached_result, subscriber) if blocked_result?(cached_result)

      entry = { subscribers: [subscriber], events: [] }
      @pending[[key, body]] = entry if deduplicate
      execute_check(uri, options, body: body, headers: headers) do |event, result|
        handle_shared_result(key, [key, body], entry, uri, headers, event, result)
      end
    end

    # The rewrite of uri by the first url_rewrites rule that matches it, or nil.
    def _url_rewrite(uri)
      return if url_rewrites.empty?

      parsed = URI(uri.to_s)
      UrlRewrites.rewrite(url_rewrites, parsed) if %w[http https].include?(parsed.scheme)
    rescue URI::InvalidURIError
      nil
    end

    # Checks the targets of a rewrite instead of uri. The link succeeds when every target succeeds, and otherwise
    # reports the first target that didn't, or the result of uri itself with fallback. The :result events of targets
    # are replaced by one for the reported result, and other events, such as :retry, are forwarded.
    def _check_rewrite(uri, options, rewrite)
      rewritten = rewrite.targets.map(&:uri).freeze
      logger.info "#{uri} : rewritten to #{rewritten.join(', ')}"
      report = lambda do |event, result|
        publish(event, result.dup.tap do |copy|
          copy.uri = URI(uri.to_s)
          copy.options = options
          copy.rewritten_uris = rewritten
        end)
      end
      outcomes = Array.new(rewrite.targets.size)
      rewrite.targets.each_with_index do |target, index|
        _check(target.uri.to_s, options, headers: target.headers, sink: lambda do |event, result|
          next if event == :result
          next report.call(event, result) unless OUTCOME_EVENTS.include?(event)

          outcomes[index] = [event, result]
          _finish_rewrite(uri, options, rewrite, outcomes, report) if outcomes.all?
        end)
      end
    end

    def _finish_rewrite(uri, options, rewrite, outcomes, report)
      event, result = outcomes.find { |outcome, _result| outcome != :success } || outcomes.first
      if event != :success && rewrite.fallback
        logger.info "#{uri} : rewrite failed, checking #{uri}"
        return _check(uri, options, sink: report)
      end

      report.call(:result, result)
      report.call(event, result)
    end

    def _finish_run
      prune_cache! if @cache_store&.prune?
    end

    # The host_headers values that apply to uri, in configuration order.
    def _matching_host_headers(uri)
      host = _host_key(uri)
      return [] unless host

      host_headers.filter_map { |pattern, values| values if _host_match?(pattern, host) }
    end

    # Merges header hashes in order; later values replace earlier ones with the same case-insensitive name.
    def _merge_headers(sources)
      sources.each_with_object({}) do |values, merged|
        values.each do |name, value|
          merged.delete_if { |existing, _value| existing.casecmp?(name.to_s) }
          merged[name.to_s] = value
        end
      end
    end

    def _host_match?(pattern, host)
      pattern.is_a?(Regexp) ? pattern.match?(host) : pattern == host
    end

    def _monotonic_time
      Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end

    def execute_check(uri, options, body: false, headers: {}, sink: nil, &handler)
      tasks = Tasks.new(
        self,
        task_klass,
        uri,
        body ? _body_methods : methods,
        options,
        headers: headers
      )
      subscriber = [uri.to_s, options, sink]
      tasks.on do |event, *args|
        handler ? handler.call(event, *args) : deliver(event, args.first, subscriber)
      end
      tasks.execute!
    end

    def publish_cached(event, cached_result, subscriber)
      result = copy_result(cached_result, subscriber)
      result.cached = true
      result.blocked = event == :blocked
      deliver(:result, result, subscriber)
      deliver(event, result, subscriber)
    end

    # Publishes a result for a submission, failing a success whose page lacks the submission's fragment.
    def deliver(event, result, subscriber)
      if %i[result success].include?(event)
        result.missing_fragment = _missing_fragment(result, subscriber.first)
        if event == :success && result.missing_fragment?
          logger.info "#{result.uri} : missing fragment ##{result.missing_fragment}"
          event = :failure
        end
      end
      sink = subscriber[2]
      sink ? sink.call(event, result) : publish(event, result)
    end

    def publish(event, result)
      result.checker = self
      outcome = OUTCOME_EVENTS.include?(event)
      results[event] << result if @results && outcome
      callback(event, result)
      callback(:complete, result) if outcome
    end

    def handle_shared_result(key, pending_key, entry, uri, headers, event, result)
      entry[:events] << [event, result]
      subscribers = entry[:subscribers].dup
      # Find the page's fragment targets once, rather than for every copy.
      result.anchors if check_fragments && %i[result success].include?(event)
      if OUTCOME_EVENTS.include?(event)
        @pending.delete(pending_key) if @pending[pending_key].equal?(entry)
        if %i[success blocked].include?(event) && request_key(uri, headers) == key
          if deduplicate && event == :success && (result.body_checked? || !@successful[key]&.body_checked?)
            @successful[key] = result
          end
          @cache_store&.store(key, result)
        end
      end
      subscribers.each { |subscriber| deliver(event, copy_result(result, subscriber), subscriber) }
    end

    # Whether checking uri needs the page body, which HEAD requests don't return.
    def _body_required?(uri)
      return true if follow_meta_refresh

      parsed = URI(uri.to_s)
      check_fragments && !_fragment_target(parsed, parsed.fragment).nil?
    rescue URI::InvalidURIError
      false
    end

    # The methods to use when the page body is needed: GET without HEAD, unless GET isn't configured.
    def _body_methods
      without_head = methods.reject { |method| method.to_s.casecmp?('HEAD') }
      without_head.any? { |method| method.to_s.casecmp?('GET') } ? without_head : methods
    end

    # The decoded fragment to look for on uri's page, or nil when there is nothing to check: no fragment,
    # #top, a text fragment, or a fragment that matches fragments_to_skip.
    def _fragment_target(uri, fragment)
      return if fragment.nil?

      target = URI.decode_uri_component(fragment.split(':~:', 2).first.to_s)
      return if target.empty? || target.casecmp?('top')

      url = uri.dup.tap { |copy| copy.fragment = nil }.to_s
      skip = fragments_to_skip.any? do |url_pattern, fragment_pattern|
        _pattern_match?(url_pattern, url) && (_pattern_match?(fragment_pattern, target) ||
          _pattern_match?(fragment_pattern, fragment))
      end
      target unless skip
    end

    def _pattern_match?(pattern, value)
      pattern.is_a?(Regexp) ? pattern.match?(value) : pattern == value
    end

    # The fragment that the final page of a successful result doesn't contain, or nil. A redirect with its
    # own fragment replaces the submitted one, as in browsers. Pages that weren't read or aren't HTML pass.
    def _missing_fragment(result, submitted)
      return unless check_fragments && result.http_success?

      submitted = URI(submitted)
      fragment = result.redirects.reverse_each.find { |hop| hop.to.fragment }&.to&.fragment || submitted.fragment
      target = _fragment_target(submitted, fragment)
      anchors = result.anchors if target
      return if anchors.nil? || anchors.include?(target) || anchors.include?(fragment)
      # GitHub prefixes the ids of rendered Markdown headings and scrolls to them with JavaScript.
      return if anchors.include?("user-content-#{target}")

      fragment
    end

    def copy_result(result, subscriber)
      result.dup.tap do |copy|
        copy.missing_fragment = nil
        copy.uri = URI(subscriber.first)
        # Without redirects, the final URL is the submitted one, including its own fragment.
        copy.result_uri = result.redirects.empty? ? URI(subscriber.first) : result.result_uri.dup
        copy.options = subscriber[1]
      end
    end

    def request_key(uri, rewrite_headers = {})
      parsed = URI(uri.to_s)
      return unless %w[http https].include?(parsed.scheme) && parsed.host && !parsed.userinfo

      # Fragments are never sent over HTTP, so links that differ only by #fragment share a check.
      parsed.fragment = nil

      attributes = Config::ATTRIBUTES - IDENTITY_EXCLUDED_ATTRIBUTES
      attributes += %i[timeout connecttimeout read_timeout open_timeout protocol].select { |key| respond_to?(key) }
      settings = attributes.to_h { |key| [key, send(key)] }
      # Only the headers sent for this URL are part of its identity, so changing the headers of other hosts keeps it.
      settings[:headers] = _merge_headers([headers] + _matching_host_headers(parsed) + [rewrite_headers])
                           .sort_by { |key, _value| key }
      settings.delete(:host_headers)
      Digest::SHA256.hexdigest(JSON.generate([task_klass.name, parsed.to_s, settings]))
    rescue URI::InvalidURIError, JSON::GeneratorError, TypeError
      nil
    end
  end
end
