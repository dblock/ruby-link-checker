# frozen_string_literal: true

shared_examples 'a link checker with fragments' do
  context 'with fragments', :aggregate_failures do
    let(:checker_options) { {} }
    let(:checker) { described_class.new(checker_options) }
    let(:url) { 'https://www.example.org/page' }
    let(:html) { '<h1 id="intro">Intro</h1><a name="legacy"></a><h2 id="café">Café</h2>' }

    around do |example|
      VCR.turned_off { example.run }
    end

    def html_page(body, content_type: 'text/html; charset=utf-8')
      { status: 200, headers: { 'Content-Type' => content_type }, body: body }
    end

    def check(*urls)
      urls.each { |url| checker.check(url) }
      checker.run if checker.respond_to?(:run)
    end

    before do
      stub_request(:any, url).to_return(html_page(html))
    end

    it 'checks an element id with GET and without HEAD' do
      check("#{url}#intro")
      expect(checker.results[:success].map { |result| result.uri.to_s }).to eq ["#{url}#intro"]
      expect(a_request(:get, url)).to have_been_made.once
      expect(a_request(:head, url)).not_to have_been_made
    end

    it 'fails a link to a missing fragment' do
      check("#{url}#missing")
      result = checker.results[:failure].first
      expect(result.code).to eq 200
      expect([result.success?, result.failure?, result.missing_fragment?]).to eq [false, true, true]
      expect(result.missing_fragment).to eq 'missing'
      expect(result.outcome).to eq :failure
      expect(result.reason).to eq 'Missing fragment #missing (HTTP 200)'
      expect(result.to_s).to eq "GET #{url}#missing : FAIL (200, missing fragment #missing)"
      expect(result.to_h).to include(missing_fragment: 'missing', outcome: :failure)
    end

    it 'publishes failure and complete events for a missing fragment' do
      events = []
      %i[result success failure complete].each { |event| checker.on(event) { events << event } }
      check("#{url}#missing")
      expect(events).to eq %i[result failure complete]
    end

    it 'matches the name of an <a> element' do
      check("#{url}#legacy")
      expect(checker.results[:success].size).to eq 1
    end

    it 'matches a percent-encoded fragment' do
      check("#{url}#caf%C3%A9")
      expect(checker.results[:success].size).to eq 1
    end

    it 'accepts empty, top, and text fragments without reading the page' do
      check("#{url}#", "#{url}#top", "#{url}#TOP", "#{url}#:~:text=Intro")
      expect(checker.results[:success].size).to eq 4
      expect(a_request(:get, url)).not_to have_been_made
    end

    it 'checks the element of a fragment with a text directive' do
      check("#{url}#intro:~:text=Intro", "#{url}#missing:~:text=Intro")
      expect(checker.results[:success].map { |result| result.uri.fragment }).to eq ['intro:~:text=Intro']
      expect(checker.results[:failure].map(&:missing_fragment)).to eq ['missing:~:text=Intro']
    end

    it 'ignores ids in comments and scripts' do
      stub_request(:any, url).to_return(html_page('<!-- <p id="one"> --><script>"<p id=\'two\'>"</script>'))
      check("#{url}#one", "#{url}#two")
      expect(checker.results[:failure].map(&:missing_fragment)).to eq %w[one two]
    end

    it 'accepts fragments of pages that are not HTML' do
      stub_request(:any, url).to_return(html_page('%PDF-1.7', content_type: 'application/pdf'))
      check("#{url}#page=3")
      expect(checker.results[:success].size).to eq 1
    end

    it 'checks application/xhtml+xml pages' do
      stub_request(:any, url).to_return(html_page(html, content_type: 'application/xhtml+xml'))
      check("#{url}#missing")
      expect(checker.results[:failure].size).to eq 1
    end

    context 'with a GitHub README' do
      let(:url) { 'https://github.com/dblock/ruby-link-checker' }
      let(:html) { File.read(File.expand_path('../fixtures/github_readme.html', __dir__)) }

      it 'matches the user-content- ids of rendered headings' do
        check("#{url}#usage", "#{url}#basic-usage", "#{url}#no-such-heading")
        expect(checker.results[:success].map { |result| result.uri.fragment }).to eq %w[usage basic-usage]
        expect(checker.results[:failure].map(&:missing_fragment)).to eq ['no-such-heading']
      end
    end

    it 'skips GitHub source line anchors by default' do
      blob = 'https://github.com/dblock/ruby-link-checker/blob/main/lib/ruby-link-checker.rb'
      stub_request(:any, blob).to_return(html_page('<div></div>'))
      check("#{blob}#L10", "#{blob}#L10-L20")
      expect(checker.results[:success].size).to eq 2
      expect(a_request(:get, blob)).not_to have_been_made
    end

    context 'with fragments_to_skip' do
      let(:checker_options) { { fragments_to_skip: { %r{\Ahttps://www\.example\.org/} => /\Aapp-/, url => 'dynamic' } } }

      it 'skips fragments that match a URL and fragment pattern' do
        check("#{url}#app-settings", "#{url}#dynamic", "#{url}#other")
        expect(checker.results[:success].map { |result| result.uri.fragment }).to eq %w[app-settings dynamic]
        expect(checker.results[:failure].map(&:missing_fragment)).to eq ['other']
      end
    end

    context 'with check_fragments disabled' do
      let(:checker_options) { { check_fragments: false } }

      it 'does not read pages' do
        check("#{url}#missing")
        expect(checker.results[:success].size).to eq 1
        expect(a_request(:head, url)).to have_been_made.once
        expect(a_request(:get, url)).not_to have_been_made
      end
    end

    context 'with only HEAD requests' do
      let(:checker_options) { { methods: %w[HEAD] } }

      it 'cannot verify fragments' do
        check("#{url}#missing")
        expect(checker.results[:success].size).to eq 1
        expect(a_request(:get, url)).not_to have_been_made
      end
    end

    context 'with redirects' do
      let(:start) { 'https://www.example.org/start' }

      it 'checks the submitted fragment on the final page' do
        stub_request(:any, start).to_return(status: 301, headers: { 'Location' => '/page' })
        check("#{start}#intro", "#{start}#missing")
        expect(checker.results[:success].map { |result| result.uri.to_s }).to eq ["#{start}#intro"]
        expect(checker.results[:failure].map(&:missing_fragment)).to eq ['missing']
      end

      it 'checks the fragment of the redirect instead of the submitted one' do
        stub_request(:any, start).to_return(status: 301, headers: { 'Location' => '/page#intro' })
        check("#{start}#missing")
        expect(checker.results[:success].size).to eq 1
      end
    end

    context 'with deduplication' do
      let(:checker_options) { { deduplicate: true } }

      it 'reads a page once for every fragment' do
        check("#{url}#intro", "#{url}#missing", "#{url}#legacy")
        expect(a_request(:get, url)).to have_been_made.once
        expect(checker.results[:success].map { |result| result.uri.fragment }).to eq %w[intro legacy]
        expect(checker.results[:failure].map(&:missing_fragment)).to eq ['missing']
      end

      it 'finds the anchors of a shared page once' do
        allow(LinkChecker::HTML).to receive(:anchors).and_call_original
        check(*Array.new(5) { |index| "#{url}#missing-#{index}" })
        expect(LinkChecker::HTML).to have_received(:anchors).once
        expect(checker.results[:failure].size).to eq 5
      end

      it 'answers a link without a fragment from a check that read the page' do
        check("#{url}#intro", url)
        expect(a_request(:get, url)).to have_been_made.once
        expect(a_request(:head, url)).not_to have_been_made
        expect(checker.results[:success].size).to eq 2
      end

      it 'reads a page that was only checked with HEAD to check a fragment' do
        check(url)
        check("#{url}#missing")
        expect(a_request(:head, url)).to have_been_made.once
        expect(a_request(:get, url)).to have_been_made.once
        expect(checker.results[:failure].map(&:missing_fragment)).to eq ['missing']
      end
    end

    context 'with persistent caching' do
      let(:directory) { Dir.mktmpdir('link-checker-spec-') }
      let(:checker_options) { { cache: { file: File.join(directory, 'cache.json'), ttl: 60 } } }

      after do
        FileUtils.remove_entry(directory)
      end

      def check_next(*urls)
        described_class.new(checker_options).tap do |next_checker|
          urls.each { |url| next_checker.check(url) }
          next_checker.run if next_checker.respond_to?(:run)
        end
      end

      it 'checks other fragments against the cached anchors of a page' do
        check("#{url}#intro")
        next_checker = check_next("#{url}#legacy", "#{url}#missing")
        expect(a_request(:get, url)).to have_been_made.once
        success = next_checker.results[:success].first
        expect([success.uri.fragment, success.cached?]).to eq ['legacy', true]
        failure = next_checker.results[:failure].first
        expect([failure.missing_fragment, failure.cached?, failure.failure?]).to eq ['missing', true, true]
      end

      it 'reads a page again when the cached success did not read it' do
        check(url)
        next_checker = check_next("#{url}#intro")
        expect(a_request(:head, url)).to have_been_made.once
        expect(a_request(:get, url)).to have_been_made.once
        expect(next_checker.results[:success].first.cached?).to be false
      end
    end
  end
end
