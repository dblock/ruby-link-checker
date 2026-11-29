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
  end
end
