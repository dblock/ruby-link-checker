# frozen_string_literal: true

shared_examples 'a link checker with url rewrites' do
  context 'with url rewrites', :aggregate_failures do
    let(:checker_options) { { url_rewrites: [LinkChecker::UrlRewrites::NPM] } }
    let(:checker) { described_class.new(checker_options) }
    let(:url) { 'https://www.npmjs.com/package/eslint' }
    let(:registry) { 'https://registry.npmjs.org/eslint' }

    around do |example|
      VCR.turned_off { example.run }
    end

    def check(*urls)
      urls.each { |url| checker.check(url) }
      checker.run if checker.respond_to?(:run)
    end

    def json
      { status: 200, headers: { 'Content-Type' => 'application/json' }, body: '{}' }
    end

    before do
      stub_request(:any, url).to_return(status: 403)
      stub_request(:any, registry).to_return(json)
      stub_request(:any, 'https://registry.npmjs.org/prettier').to_return(json)
      stub_request(:any, 'https://registry.npmjs.org/missing').to_return(status: 404)
    end

    it 'checks the rewritten URL instead, with its headers' do
      check(url)
      result = checker.results[:success].first
      expect([result.uri.to_s, result.result_uri.to_s, result.code]).to eq [url, registry, 200]
      expect(result.rewritten_uris.map(&:to_s)).to eq [registry]
      expect(result.to_h[:rewritten_urls]).to eq [registry]
      accept = LinkChecker::UrlRewrites::NPM::ACCEPT
      expect(a_request(:head, registry).with(headers: { 'Accept' => accept })).to have_been_made.once
      expect(a_request(:any, url)).not_to have_been_made
    end

    it 'publishes the events of the rewritten URL for the submitted URL' do
      events = []
      %i[result success failure complete].each do |event|
        checker.on(event) { |result| events << [event, result.uri.to_s] }
      end
      check(url)
      expect(events).to eq [[:result, url], [:success, url], [:complete, url]]
    end

    it 'does not rewrite without rules' do
      checker = described_class.new
      checker.check(url)
      checker.run if checker.respond_to?(:run)
      expect(checker.results[:blocked].map(&:code)).to eq [403]
      expect(a_request(:any, registry)).not_to have_been_made
    end

    it 'succeeds when every rewritten URL succeeds' do
      events = []
      %i[result success complete].each { |event| checker.on(event) { events << event } }
      check('https://npmtrends.com/eslint-vs-prettier')
      expect(checker.results[:success].first.rewritten_uris.size).to eq 2
      expect(events).to eq %i[result success complete]
    end

    it 'reports the first rewritten URL that fails' do
      check('https://npmtrends.com/eslint-vs-missing-vs-prettier')
      result = checker.results[:failure].first
      expect([result.uri.to_s, result.result_uri.to_s, result.code]).to eq [
        'https://npmtrends.com/eslint-vs-missing-vs-prettier', 'https://registry.npmjs.org/missing', 404
      ]
      expect(checker.results.values.flatten.size).to eq 1
    end

    it 'keeps the options of each submission' do
      checker.check(url, location: 'one.md')
      checker.check(url, location: 'two.md')
      checker.run if checker.respond_to?(:run)
      expect(checker.results[:success].map(&:options)).to eq [{ location: 'one.md' }, { location: 'two.md' }]
    end

    context 'with deduplication' do
      let(:checker_options) { { url_rewrites: [LinkChecker::UrlRewrites::NPM], deduplicate: true } }

      it 'shares the check of a rewritten URL' do
        check(url, 'https://npmjs.com/eslint', 'https://npmtrends.com/eslint-vs-prettier')
        expect(checker.results[:success].size).to eq 3
        expect(a_request(:head, registry)).to have_been_made.once
      end
    end

    context 'with a pattern rule' do
      let(:rule) do
        { match: %r{\Ahttps://www\.example\.org/}, to: 'https://mirror.example.org/', headers: { 'X-Token' => 'secret' } }
      end
      let(:checker_options) { { url_rewrites: [rule] } }

      def mirror
        'https://mirror.example.org/docs/page'
      end

      before do
        stub_request(:any, 'https://www.example.org/docs/page').to_return(status: 200)
      end

      it 'fails without fallback' do
        stub_request(:any, mirror).to_return(status: 404)
        check('https://www.example.org/docs/page')
        expect(checker.results[:failure].map { |result| result.result_uri.to_s }).to eq [mirror]
        expect(a_request(:any, 'https://www.example.org/docs/page')).not_to have_been_made
      end

      it 'does not send its headers to the hosts that the rewritten URL redirects to' do
        stub_request(:any, mirror).to_return(status: 301, headers: { 'Location' => 'https://other.example.org/page' })
        stub_request(:any, 'https://other.example.org/page').to_return(status: 200)
        check('https://www.example.org/docs/page')
        expect(checker.results[:success].size).to eq 1
        expect(a_request(:head, mirror).with(headers: { 'X-Token' => 'secret' })).to have_been_made.once
        expect(a_request(:head, 'https://other.example.org/page').with { |request| request.headers.key?('X-Token') })
          .not_to have_been_made
      end

      context 'with fallback' do
        let(:rule) { { match: %r{\Ahttps://www\.example\.org/}, to: 'https://mirror.example.org/', fallback: true } }

        it 'checks the submitted URL when the rewritten URL fails' do
          stub_request(:any, mirror).to_return(status: 404)
          check('https://www.example.org/docs/page')
          result = checker.results[:success].first
          expect([result.uri.to_s, result.result_uri.to_s, result.rewritten_uris.map(&:to_s)]).to eq [
            'https://www.example.org/docs/page', 'https://www.example.org/docs/page', [mirror]
          ]
          expect(checker.results.values.flatten.size).to eq 1
        end

        it 'publishes the result of the submitted URL once' do
          stub_request(:any, mirror).to_return(status: 404)
          events = []
          %i[result success failure complete].each { |event| checker.on(event) { events << event } }
          check('https://www.example.org/docs/page')
          expect(events).to eq %i[result success complete]
        end
      end
    end
  end
end
