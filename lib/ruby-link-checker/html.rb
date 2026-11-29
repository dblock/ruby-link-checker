# frozen_string_literal: true

module LinkChecker
  # A minimal HTML start-tag scanner, enough to find fragment targets without an HTML parser dependency.
  module HTML
    MEDIA_TYPES = %w[text/html application/xhtml+xml].freeze

    # Comments and elements whose content is raw text, which can't contain elements, including noscript in browsers
    # that run scripts.
    RAW_TEXT = %w[script style textarea title xmp iframe noembed noframes noscript].freeze
    IGNORED = %r{<!--.*?(?:-->|\z)|<(#{RAW_TEXT.join('|')})\b[^>]*>.*?(?:</\1\s*>|\z)}mi
    TAG = %r{<([a-zA-Z][^\s/>]*)((?:[^>"']|"[^"]*"|'[^']*')*)>}m
    ATTRIBUTE = %r{([^\s"'>/=]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+)))?}
    # Tags with an id or name attribute that has a value; the characters before a name are those that end the previous
    # one in ATTRIBUTE, so a tag that ATTRIBUTE finds such an attribute in always matches.
    ANCHOR_ATTRIBUTES = %r{(?:\A|[\s"'/=])(?:id|name)\s*=}i
    REFRESH_ATTRIBUTES = %r{(?:\A|[\s"'/=])http-equiv\s*=}i
    # Pages without this text have no refresh, and are much faster to search than to scan.
    REFRESH_TEXT = /http-equiv/i
    ENTITY = /&(?:#(\d+)|#[xX](\h+)|(amp|lt|gt|quot|apos));/
    ENTITIES = { 'amp' => '&', 'lt' => '<', 'gt' => '>', 'quot' => '"', 'apos' => "'" }.freeze
    WHITESPACE = "\t\n\f\r "

    module_function

    # Whether a Content-Type header value is an HTML media type.
    def html?(content_type)
      MEDIA_TYPES.include?(content_type.to_s.split(';').first.to_s.strip.downcase)
    end

    # Yields the lower-cased name and attributes of each start tag, keeping the first of duplicate attributes. With a
    # filter, skips the tags whose attributes don't match it without parsing them.
    def each_tag(body, filter = nil)
      return enum_for(:each_tag, body, filter) unless block_given?

      text = body.to_s.dup.force_encoding(Encoding::UTF_8).scrub.gsub(IGNORED, '')
      text.scan(TAG) do |name, attributes|
        next if filter && !filter.match?(attributes)

        values = {}
        attributes.scan(ATTRIBUTE) do |key, double, single, bare|
          values[key.downcase] ||= unescape(double || single || bare || '')
        end
        yield name.downcase, values
      end
    end

    # The fragment targets of a page: element ids and the names of <a> elements.
    def anchors(body)
      each_tag(body, ANCHOR_ATTRIBUTES).with_object(Set.new) do |(name, attributes), anchors|
        anchors << attributes['id'] unless attributes['id'].to_s.empty?
        anchors << attributes['name'] if name == 'a' && !attributes['name'].to_s.empty?
      end
    end

    # The URL of the first valid <meta http-equiv="refresh"> of a page, or nil when it has none or refreshes itself.
    def meta_refresh(body)
      return unless body.to_s.b.match?(REFRESH_TEXT)

      each_tag(body, REFRESH_ATTRIBUTES) do |name, attributes|
        next unless name == 'meta' && attributes['http-equiv'].to_s.strip.casecmp?('refresh') && attributes['content']

        # A refresh without a URL reloads the page itself, and stops later refreshes.
        refresh = refresh_url(attributes['content'])
        return refresh.empty? ? nil : refresh unless refresh.nil?
      end
      nil
    end

    # Parses the content of a declarative refresh, returning its URL, "" without a URL, or nil when it's invalid.
    # https://html.spec.whatwg.org/multipage/semantics.html#shared-declarative-refresh-steps
    def refresh_url(content)
      time = /\A[#{WHITESPACE}]*[\d.]+/o.match(content)
      return unless time

      rest = time.post_match
      return '' if rest.empty?
      return unless rest.match?(/\A[;,#{WHITESPACE}]/o)

      rest = rest.sub(/\A[#{WHITESPACE}]*[;,]?[#{WHITESPACE}]*/o, '')
      if (prefix = /\Aurl[#{WHITESPACE}]*=[#{WHITESPACE}]*/io.match(rest))
        rest = prefix.post_match
      elsif rest.match?(/\Au/i)
        return rest.strip
      end
      quote = rest[0] if ['"', "'"].include?(rest[0])
      rest = rest[1..].split(quote, 2).first.to_s if quote
      rest.strip
    end

    # Decodes numeric character references, replacing invalid code points with U+FFFD, and the predefined XML entities.
    def unescape(value)
      value.gsub(ENTITY) do
        if Regexp.last_match(1) then Regexp.last_match(1).to_i.chr(Encoding::UTF_8)
        elsif Regexp.last_match(2) then Regexp.last_match(2).to_i(16).chr(Encoding::UTF_8)
        else ENTITIES[Regexp.last_match(3)]
        end
      rescue RangeError
        "\uFFFD"
      end
    end
  end
end
