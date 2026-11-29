require 'time'

module LinkChecker
  class Tasks
    include LinkChecker::Callbacks

    attr_reader :result, :uri, :original_uri

    def initialize(checker, task_klass, uri, methods, options = {}, headers: {})
      @uri = uri
      # The headers of a URL rewrite are only sent to its host, never to the hosts that it redirects to.
      @headers = headers
      @headers_host = checker._host_key(uri)
      @retries_left = checker.retries
      @rate_limit_retries_left = checker.rate_limit_retries
      @retry_count = 0
      @methods_left = methods.dup
      @methods = methods.dup
      @task_klass = task_klass
      @checker = checker
      @logger = checker.logger
      @redirects = [uri]
      @hops = []
      @options = options
      raise ArgumentError, :tasks_klass unless @task_klass && @task_klass < ::LinkChecker::Task
    end

    def new_task(uri, method, original_uri, options)
      task_klass.new(checker, uri, method, original_uri, options)
    end

    def execute!
      if rate_limit_retry?
        @rate_limit_retries_left -= 1
        checker._rate_limit!(checker._host_key(@result.result_uri), @result)
        retry! @result
        _queue_task(uri, method, original_uri || uri, options)
      elsif retry?
        @retries_left -= 1
        @retry_count += 1
        retry! @result
        _queue_task(uri, method, original_uri || uri, options, delay: _retry_delay)
      elsif methods_left.any?
        @method = methods_left.shift
        @uri = URI(@uri) unless @uri.is_a?(URI)
        @redirects = [@uri] if @result.nil?
        _queue_task(uri, method, original_uri || uri, options)
      elsif @result && result.error?
        error! @result
      elsif checker.blocked_result?(@result)
        @result.blocked = true
        blocked! @result
      else
        failure! @result
      end
    rescue StandardError => e
      logger.error("#{self}##{__method__}") { e }
      _handle_result ResultError.new(uri, method, original_uri || uri, e, options)
    end

    private

    attr_reader :logger, :methods_left, :options, :task_klass, :redirects, :checker, :method

    def retries
      checker.retries
    end

    def first_time?
      !!method.nil?
    end

    def retries_left
      @retries_left ||= retries
    end

    def retry?
      !first_time? && retries_left > 0 && retryable?
    end

    def rate_limit_retry?
      !first_time? && @rate_limit_retries_left.positive? && result && checker.rate_limited?(result)
    end

    def retryable?
      return false unless result
      return result.error? || result.failure? if checker.retry_status_codes.nil?
      return %i[timeout connection].include?(result.error_type) if result.error?

      result.failure? && checker.retry_status_codes.include?(result.code)
    end

    def _retry_delay
      delay = checker.retry_after.zero? ? 0 : checker.retry_after * (checker.retry_backoff**(@retry_count - 1))
      delay = [delay, result.retry_after_delay].max if checker.respect_retry_after
      delay *= 1 + (rand * checker.retry_jitter) if checker.retry_jitter.positive?
      [delay, checker.max_retry_delay].min
    end

    def _queue_task(uri, method, original_uri, options = {}, delay: 0)
      task = new_task(uri, method, original_uri, options)
      task.delay = delay
      task.headers = @headers if @headers.any? && checker._host_key(uri) == @headers_host
      task.on :result do |result|
        _handle_result result
      end
      task.run!
    rescue StandardError => e
      logger.error("#{self}##{__method__}") { e }
      _handle_result ResultError.new(uri, method, original_uri, e, options)
    end

    # Follows a redirect hop with code, or a meta refresh without one, to the resolved URI to.
    def _follow!(result, to, code)
      @hops << Redirect.new(uri: result.result_uri, code: code, to: to)
      raise LinkChecker::Errors::RedirectLoopError, redirects.push(to) if redirects.include?(to)
      if redirects.length - 1 >= checker.max_redirects
        raise LinkChecker::Errors::RedirectLimitError.new(checker.max_redirects, redirects + [to])
      end

      redirects << to
      _queue_task(to, result.method, result.uri, options)
    end

    # The resolved target of the meta refresh of a page that was read, or nil. Marks the result when the target isn't
    # a valid HTTP(S) URL.
    def _meta_refresh_target(result)
      refresh = result.meta_refresh if result.http_success?
      return if refresh.nil?

      to = URI.join(result.result_uri, refresh)
      return to if to.is_a?(URI::HTTP) && to.host

      result.invalid_meta_refresh = refresh
      nil
    rescue URI::InvalidURIError
      result.invalid_meta_refresh = refresh
      nil
    end

    def _retries_left_s
      return nil unless retry? && retries_left > 0

      if retries_left == 1
        '1 retry left'
      else
        "#{retries_left} retries left"
      end
    end

    def _handle_result(result)
      @result = result
      result.redirects = @hops.dup.freeze unless result.redirect?
      refresh_to = _meta_refresh_target(result)
      retry_text = " (#{_retries_left_s})" if retry? && (result.error? || result.failure?)
      retry_text = ' (rate limited)' if !first_time? && @rate_limit_retries_left.positive? && checker.rate_limited?(result)
      logger.info "#{' ' * (redirects.count - 1)}#{result}#{retry_text}"
      result! result
      unless result.error? || checker.rate_limited?(result)
        checker._rate_limit_reset!(checker._host_key(result.result_uri))
      end
      if result.redirect?
        redirect! result
        _follow!(result, URI.join(result.result_uri, result.redirect_to), result.code)
      elsif result.invalid_meta_refresh?
        failure! result
      elsif refresh_to
        logger.info "#{' ' * (redirects.count - 1)}#{result.result_uri} : META REFRESH (#{refresh_to})"
        _follow!(result, refresh_to, nil)
      elsif result.success?
        success! result
      else
        @redirects = [uri]
        @hops = []
        execute!
      end
    rescue StandardError => e
      logger.error("#{self}##{__method__}") { e } rescue nil
      error_result = ResultError.new(result.result_uri, result.method, result.uri, e, options)
      error_result.redirects = @hops.dup.freeze
      result! error_result
      error! error_result
    end
  end
end
