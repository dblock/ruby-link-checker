# frozen_string_literal: true

shared_examples 'a link checker with meta refresh' do
  context 'with meta refresh', :aggregate_failures do
    let(:checker_options) { {} }
    let(:checker) { described_class.new(checker_options) }
    let(:url) { 'https://www.example.org/old' }
    let(:target) { 'https://www.example.org/new' }

    around do |example|
      VCR.turned_off { example.run }
    end

    def refresh_page(content, body: '')
      {
        status: 200, headers: { 'Content-Type' => 'text/html' },
        body: "<head><meta http-equiv=\"refresh\" content=\"#{content}\"></head>#{body}"
      }
    end

    def check(*urls)
      urls.each { |url| checker.check(url) }
      checker.run if checker.respond_to?(:run)
    end

    before do
      stub_request(:any, url).to_return(refresh_page('0; url=/new'))
      stub_request(:any, target).to_return(status: 200, headers: { 'Content-Type' => 'text/html' }, body: '<p id="intro">')
    end

    it 'does not read pages by default' do
      check(url)
      expect(a_request(:head, url)).to have_been_made.once
      expect(a_request(:get, url)).not_to have_been_made
      expect(a_request(:any, target)).not_to have_been_made
    end

    context 'with follow_meta_refresh' do
      let(:checker_options) { { follow_meta_refresh: true } }

      it 'follows the refresh with GET' do
        check(url)
        result = checker.results[:success].first
        expect(result.uri.to_s).to eq url
        expect(result.result_uri.to_s).to eq target
        expect(result.redirects.map { |hop| [hop.uri.to_s, hop.code, hop.to.to_s, hop.meta_refresh?] }).to eq [
          [url, nil, target, true]
        ]
        expect([result.permanent_redirect?, result.to_h[:redirects]]).to eq [false, [{ url: url, code: nil, to: target }]]
      end

      it 'reads pages without a fragment with GET' do
        check(url)
        expect(a_request(:head, url)).not_to have_been_made
        expect(a_request(:get, target)).to have_been_made.once
      end

      it 'follows a refresh after an HTTP redirect, with any delay' do
        start = 'https://www.example.org/start'
        stub_request(:any, start).to_return(status: 301, headers: { 'Location' => '/old' })
        stub_request(:any, url).to_return(refresh_page('300; url=/new'))
        check(start)
        expect(checker.results[:success].first.redirects.map(&:code)).to eq [301, nil]
      end

      it 'ignores a refresh without a URL' do
        stub_request(:any, url).to_return(refresh_page('30'))
        check(url)
        expect(checker.results[:success].first.redirects).to eq []
      end

      it 'fails a target that is gone' do
        stub_request(:any, target).to_return(status: 404)
        check(url)
        expect(checker.results[:failure].map { |result| [result.result_uri.to_s, result.code] }).to eq [[target, 404]]
      end

      it 'fails an invalid target' do
        stub_request(:any, url).to_return(refresh_page('0; url=mailto:someone@example.org'))
        check(url)
        result = checker.results[:failure].first
        expect([result.success?, result.failure?, result.code]).to eq [false, true, 200]
        expect(result.invalid_meta_refresh).to eq 'mailto:someone@example.org'
        expect(result.reason).to eq 'Invalid meta refresh URL (HTTP 200)'
        expect(result.to_s).to eq "GET #{url} : FAIL (200, invalid meta refresh URL mailto:someone@example.org)"
        expect(a_request(:get, url)).to have_been_made.once
      end

      it 'fails a target that is not a URL' do
        stub_request(:any, url).to_return(refresh_page('0; url=http://[invalid'))
        check(url)
        expect(checker.results[:failure].map(&:invalid_meta_refresh)).to eq ['http://[invalid']
      end

      it 'detects refresh loops' do
        stub_request(:any, target).to_return(refresh_page('0; url=/old'))
        check(url)
        result = checker.results[:error].first
        expect(result.reason).to eq 'Redirect loop'
        expect(result.redirects.map(&:meta_refresh?)).to eq [true, true]
      end

      context 'with max_redirects' do
        let(:checker_options) { { follow_meta_refresh: true, max_redirects: 0 } }

        it 'counts refreshes as redirects' do
          check(url)
          expect(checker.results[:error].map(&:reason)).to eq ['Too many redirects']
        end
      end
    end

    it 'follows a refresh of a page read to check a fragment, and checks the fragment of the refresh' do
      stub_request(:any, url).to_return(refresh_page('0; url=/new#intro'))
      check("#{url}#missing")
      expect(checker.results[:success].map { |result| result.result_uri.to_s }).to eq ["#{target}#intro"]
    end

    it 'checks the submitted fragment on the page a refresh leads to' do
      check("#{url}#intro", "#{url}#missing")
      expect(checker.results[:success].size).to eq 1
      expect(checker.results[:failure].map(&:missing_fragment)).to eq ['missing']
    end

    context 'with persistent caching' do
      let(:directory) { Dir.mktmpdir('link-checker-spec-') }
      let(:checker_options) { { follow_meta_refresh: true, cache: { file: File.join(directory, 'cache.json'), ttl: 60 } } }

      after do
        FileUtils.remove_entry(directory)
      end

      it 'caches the refresh hop' do
        check(url)
        next_checker = described_class.new(checker_options)
        next_checker.check(url)
        next_checker.run if next_checker.respond_to?(:run)
        result = next_checker.results[:success].first
        expect([result.cached?, result.redirects.map(&:meta_refresh?)]).to eq [true, [true]]
        expect(a_request(:get, url)).to have_been_made.once
      end
    end
  end
end
