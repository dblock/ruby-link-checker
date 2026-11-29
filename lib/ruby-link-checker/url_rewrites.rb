# frozen_string_literal: true

module LinkChecker
  # Built-in url_rewrites rules.
  module UrlRewrites
    # A rewritten URL and the headers to send with it.
    Target = Data.define(:uri, :headers)
    # The targets that a rule rewrote a URL to, and whether to check the URL itself when one fails.
    Rewrite = Data.define(:targets, :fallback)

    # Checks npm package pages and npm trends comparisons, which challenge bots, with the npm registry.
    module NPM
      ACCEPT = 'application/vnd.npm.install-v1+json; q=1.0, application/json; q=0.8, */*'
      PACKAGE = %r{\A/(?:package/)?(@[^/]+/[^/]+|[^/@~][^/]*)/?\z}
      COMPARISON = %r{\A/(.+?)/?\z}

      module_function

      # The registry URLs of the packages of uri, with their headers, or nil when uri isn't an npm page.
      def call(uri)
        return unless uri.is_a?(URI::HTTP)

        names = case uri.host&.downcase
                when 'npmjs.com', 'www.npmjs.com' then PACKAGE.match(uri.path)&.captures
                when 'npmtrends.com', 'www.npmtrends.com' then COMPARISON.match(uri.path)&.[](1)&.split('-vs-')
                end
        names&.map { |name| ["https://registry.npmjs.org/#{name}", { 'Accept' => ACCEPT }] }
      end
    end

    module_function

    # The rewrite of uri by the first rule that matches it, or nil.
    def rewrite(rules, uri)
      rules.each do |rule|
        rewrite = rule.respond_to?(:call) ? _call(rule, uri) : _rule(rule, uri)
        return rewrite if rewrite
      end
      nil
    end

    # Whether rule is a callable or a Hash with a Regexp :match, a String :to, and optional :headers and :fallback.
    def valid_rule?(rule)
      return true if rule.respond_to?(:call)
      return false unless rule.is_a?(Hash) && (rule.keys - %i[match to headers fallback]).empty?

      rule[:match].is_a?(Regexp) && rule[:to].is_a?(String) && [nil, true, false].include?(rule[:fallback]) &&
        (rule[:headers].nil? || (rule[:headers].is_a?(Hash) && rule[:headers].all? { |key, value| _header?(key, value) }))
    end

    def _rule(rule, uri)
      url = uri.to_s
      return unless rule[:match].match?(url)

      _rewrite(uri, [[url.sub(rule[:match], rule[:to]), rule[:headers] || {}]], rule[:fallback] == true)
    end

    def _call(rule, uri)
      value = rule.call(uri)
      return if value.nil?

      value = [value] unless value.is_a?(Array) && !(value.size == 2 && value.last.is_a?(Hash))
      _rewrite(uri, value.map { |target| target.is_a?(Array) ? target : [target, {}] }, false)
    end

    def _rewrite(uri, targets, fallback)
      return if targets.empty?

      Rewrite.new(targets: targets.map { |url, headers| _target(uri, url, headers) }.freeze, fallback: fallback)
    end

    def _target(uri, url, headers)
      parsed = URI(url.to_s)
      unless parsed.is_a?(URI::HTTP) && parsed.host && headers.is_a?(Hash) && headers.all? { |key, value| _header?(key, value) }
        raise ArgumentError, "Invalid URL rewrite of #{uri}: #{url.inspect}, #{headers.inspect}."
      end

      Target.new(uri: parsed, headers: headers.to_h { |key, value| [key.to_s, value] }.freeze)
    rescue URI::InvalidURIError
      raise ArgumentError, "Invalid URL rewrite of #{uri}: #{url.inspect}."
    end

    def _header?(key, value)
      (key.is_a?(String) || key.is_a?(Symbol)) && value.is_a?(String)
    end
  end
end
