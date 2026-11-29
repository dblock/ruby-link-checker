# frozen_string_literal: true

require 'spec_helper'

describe LinkChecker::HTML do
  describe '.html?' do
    it 'recognizes HTML media types with parameters and any case' do
      expect(described_class.html?('text/html; charset=utf-8')).to be true
      expect(described_class.html?('Application/XHTML+XML')).to be true
      expect(described_class.html?('text/plain')).to be false
      expect(described_class.html?(nil)).to be false
    end
  end

  describe '.anchors' do
    it 'collects ids of any element and names of <a> elements' do
      html = '<DIV ID="one"></DIV><a name=two></a><input name="three"><p id=\'four\' id="ignored">'
      expect(described_class.anchors(html)).to eq Set['one', 'two', 'four']
    end

    it 'handles quoted > and decodes character references' do
      html = '<a title="a > b" id="x&amp;y"></a><p id="&#233;t&#xE9;"></p>'
      expect(described_class.anchors(html)).to eq Set['x&y', 'été']
    end

    it 'replaces invalid character references' do
      expect(described_class.anchors('<p id="a&#99999999;b"><p id="&#xD800;">')).to eq Set["a\uFFFDb", "\uFFFD"]
    end

    it 'skips empty ids, comments, and raw text elements' do
      html = '<p id=""></p><!-- <p id="c"> --><style>#s { }</style><textarea><p id="t"></textarea><p id="kept">'
      expect(described_class.anchors(html)).to eq Set['kept']
    end

    context 'with tags whose attributes look like anchors' do
      let(:html) do
        <<~HTML
          <p id=a><p ID = "b"><p	id='c'><p class="x"id="d"><p class='x'name='e'><a/name=f><p =id=g><p class=id=h>
          <p data-id="i"><p xid="j"><p idx="k"><a name><a NAME=l><p title="id=m"><div id="o" id="p">
          <a href="/" name="q" id="r"><p
          id
          =
          n>
        HTML
      end

      def scan_every_tag(html)
        described_class.each_tag(html).with_object(Set.new) do |(name, attributes), anchors|
          anchors << attributes['id'] unless attributes['id'].to_s.empty?
          anchors << attributes['name'] if name == 'a' && !attributes['name'].to_s.empty?
        end
      end

      it 'finds the same anchors as a scan of every tag' do
        expect(described_class.anchors(html)).to eq scan_every_tag(html)
        expect(described_class.anchors(html)).to eq Set['a', 'b', 'c', 'd', 'f', 'g', 'l', 'n', 'o', 'q', 'r']
      end
    end

    it 'scans bodies with invalid UTF-8' do
      expect(described_class.anchors((+"<p id=\"ok\">\xFF").force_encoding(Encoding::BINARY))).to eq Set['ok']
    end

    it 'skips noscript, which browsers that run scripts do not parse' do
      expect(described_class.anchors('<noscript><p id="n"></noscript><p id="kept">')).to eq Set['kept']
    end
  end

  describe '.refresh_url' do
    {
      '0; url=/next' => '/next',
      '0;URL=/next' => '/next',
      '5, url = /next ' => '/next',
      '0 /next' => '/next',
      '1.5; url="/a b"c' => '/a b',
      "0; url='/next'" => '/next',
      '0; url="/open' => '/open',
      '0; /next' => '/next',
      '0; uri=/next' => 'uri=/next',
      '0; "/quoted"' => '/quoted',
      '.5; url=/next' => '/next',
      '  3' => '',
      '3;' => '',
      '' => nil,
      'url=/next' => nil,
      '-1; url=/next' => nil,
      '3x; url=/next' => nil
    }.each do |content, url|
      it "parses #{content.inspect} as #{url.inspect}" do
        expect(described_class.refresh_url(content)).to eq url
      end
    end
  end

  describe '.meta_refresh' do
    it 'finds http-equiv in any case, spacing, and attribute order' do
      expect(described_class.meta_refresh('<meta content="0;url=/a" HTTP-EQUIV = refresh>')).to eq '/a'
      expect(described_class.meta_refresh("<meta content='0;url=/b'http-equiv='Refresh'>")).to eq '/b'
      expect(described_class.meta_refresh('<meta/http-equiv=refresh content=0;url=/c>')).to eq '/c'
      expect(described_class.meta_refresh('<meta data-http-equiv=refresh content=0;url=/d>')).to be_nil
    end

    it 'finds refreshes in pages with invalid UTF-8, and skips pages without http-equiv' do
      expect(described_class.meta_refresh("\xFF<meta http-equiv=refresh content=0;url=/e>".b)).to eq '/e'
      expect(described_class.meta_refresh(+"\xFF<meta content=0;url=/f>")).to be_nil
    end

    it 'returns the URL of the first valid refresh' do
      html = '<meta http-equiv="Refresh" content="x"><META HTTP-EQUIV=" refresh " content="0; url=/a">' \
             '<meta http-equiv="refresh" content="0; url=/b">'
      expect(described_class.meta_refresh(html)).to eq '/a'
    end

    it 'stops at a refresh without a URL' do
      html = '<meta http-equiv="refresh" content="30"><meta http-equiv="refresh" content="0; url=/b">'
      expect(described_class.meta_refresh(html)).to be_nil
    end

    it 'ignores other meta elements, refreshes without content, and noscript' do
      html = '<meta name="refresh" content="0; url=/a"><meta http-equiv="refresh">' \
             '<noscript><meta http-equiv="refresh" content="0; url=/b"></noscript>'
      expect(described_class.meta_refresh(html)).to be_nil
    end
  end
end
