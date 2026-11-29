# frozen_string_literal: true

module LinkChecker
  # A minimal HTML start-tag scanner, enough to find fragment targets without an HTML parser dependency.
  module HTML
    MEDIA_TYPES = %w[text/html application/xhtml+xml].freeze

    # Comments and elements whose content is raw text, which can't contain elements.
    IGNORED = %r{<!--.*?(?:-->|\z)|<(script|style|textarea|title|xmp|iframe|noembed|noframes)\b[^>]*>.*?(?:</\1\s*>|\z)}mi
    TAG = %r{<([a-zA-Z][^\s/>]*)((?:[^>"']|"[^"]*"|'[^']*')*)>}m
    ATTRIBUTE = %r{([^\s"'>/=]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+)))?}
    # Tags with an id or name attribute that has a value; the characters before a name are those that end the previous
    # one in ATTRIBUTE, so a tag that ATTRIBUTE finds such an attribute in always matches.
    ANCHOR_ATTRIBUTES = %r{(?:\A|[\s"'/=])(?:id|name)\s*=}i
    ENTITY = /&(?:#(\d+)|#[xX](\h+)|(amp|lt|gt|quot|apos));/
    ENTITIES = { 'amp' => '&', 'lt' => '<', 'gt' => '>', 'quot' => '"', 'apos' => "'" }.freeze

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
