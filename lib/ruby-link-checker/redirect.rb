# frozen_string_literal: true

module LinkChecker
  # A redirect hop: uri responded with code and redirected to the resolved target uri, to. The code of a hop by a
  # <meta http-equiv="refresh"> of a page is nil.
  Redirect = Data.define(:uri, :code, :to) do
    # Whether the hop was a <meta http-equiv="refresh"> of a page rather than an HTTP redirect.
    def meta_refresh?
      code.nil?
    end

    # Whether the hop was a permanent redirect (301 or 308).
    def permanent?
      [301, 308].include?(code)
    end
  end
end
