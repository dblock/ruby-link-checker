# frozen_string_literal: true
require 'spec_helper'

describe LinkChecker::Config do
  describe '#configure' do
    context 'methods' do
      before do
        LinkChecker.configure do |config|
          config.methods = %w[GET]
        end
      end

      it 'sets methods' do
        expect(LinkChecker.config.methods).to eq %w[GET]
      end
    end

    context 'retries' do
      it 'requires a positive integer' do
        expect { LinkChecker.config.retries = -1 }.to raise_error ArgumentError, 'Invalid number of retries: -1'
      end

      context 'blocked_status_codes' do
        it 'accepts non-standard status codes' do
          LinkChecker.config.blocked_status_codes = [403, 999]
          expect(LinkChecker.config.blocked_status_codes).to eq [403, 999]
        end

        it 'treats nil as no blocked status codes' do
          LinkChecker.config.blocked_status_codes = nil
          expect(LinkChecker.config.blocked_status_codes).to eq []
        end

        it 'rejects status codes out of range' do
          message = 'Invalid blocked status codes: [1000]'
          expect { LinkChecker.config.blocked_status_codes = [1000] }.to raise_error ArgumentError, message
        end

        it 'rejects values that are not arrays' do
          message = 'Invalid blocked status codes: 403'
          expect { LinkChecker.config.blocked_status_codes = '403' }.to raise_error ArgumentError, message
        end
      end

      context 'detect_challenges' do
        it 'requires a boolean' do
          message = 'Invalid detect_challenges: yes'
          expect { LinkChecker.config.detect_challenges = 'yes' }.to raise_error ArgumentError, message
        end
      end

      context 'check_fragments' do
        it 'is enabled by default' do
          expect(LinkChecker.config.check_fragments).to be true
        end

        it 'requires a boolean' do
          message = 'Invalid check_fragments: yes'
          expect { LinkChecker.config.check_fragments = 'yes' }.to raise_error ArgumentError, message
        end
      end

      context 'url_rewrites' do
        it 'is empty by default' do
          expect(LinkChecker.config.url_rewrites).to eq []
        end

        it 'treats nil as no rewrites' do
          LinkChecker.config.url_rewrites = nil
          expect(LinkChecker.config.url_rewrites).to eq []
        end

        it 'rejects invalid rules' do
          expect { LinkChecker.config.url_rewrites = [{ match: /x/ }] }.to raise_error(
            ArgumentError, /Invalid url_rewrites/
          )
          expect { LinkChecker.config.url_rewrites = LinkChecker::UrlRewrites::NPM }.to raise_error ArgumentError
        end
      end

      context 'follow_meta_refresh' do
        it 'is disabled by default' do
          expect(LinkChecker.config.follow_meta_refresh).to be false
        end

        it 'requires a boolean' do
          message = 'Invalid follow_meta_refresh: yes'
          expect { LinkChecker.config.follow_meta_refresh = 'yes' }.to raise_error ArgumentError, message
        end
      end

      context 'fragments_to_skip' do
        it 'skips GitHub source line anchors by default' do
          expect(LinkChecker.config.fragments_to_skip).to eq LinkChecker::Config::DEFAULT_FRAGMENTS_TO_SKIP
        end

        it 'treats nil as no fragments to skip' do
          LinkChecker.config.fragments_to_skip = nil
          expect(LinkChecker.config.fragments_to_skip).to eq({})
        end

        it 'rejects invalid patterns' do
          expect { LinkChecker.config.fragments_to_skip = { 'https://www.example.org/' => 1 } }.to raise_error(
            ArgumentError, /Invalid fragments to skip/
          )
          expect { LinkChecker.config.fragments_to_skip = ['top'] }.to raise_error ArgumentError
        end
      end

      context 'host_headers' do
        it 'treats nil as no host headers' do
          LinkChecker.config.host_headers = nil
          expect(LinkChecker.config.host_headers).to eq({})
        end

        it 'rejects invalid host patterns' do
          expect { LinkChecker.config.host_headers = { 1 => {} } }.to raise_error ArgumentError, /Invalid host headers/
        end

        it 'rejects invalid headers' do
          expect { LinkChecker.config.host_headers = { 'www.example.org' => 'Accept' } }.to raise_error ArgumentError
        end
      end

      context 'rate limiting' do
        it 'validates retries' do
          expect { LinkChecker.config.rate_limit_retries = -1 }.to raise_error ArgumentError, /rate limit retries/
        end

        it 'validates status codes' do
          expect { LinkChecker.config.rate_limit_status_codes = [1000] }.to raise_error ArgumentError, /rate limit status/
          LinkChecker.config.rate_limit_status_codes = nil
          expect(LinkChecker.config.rate_limit_status_codes).to eq []
        end

        it 'validates delays' do
          expect { LinkChecker.config.rate_limit_backoff = -1 }.to raise_error ArgumentError, /rate_limit_backoff/
          expect { LinkChecker.config.max_rate_limit_delay = Float::NAN }.to raise_error ArgumentError, /max_rate_limit/
        end
      end

      context 'max_concurrency_per_host' do
        it 'requires a positive integer' do
          message = 'Invalid concurrency limit per host: 0'
          expect { LinkChecker.config.max_concurrency_per_host = 0 }.to raise_error ArgumentError, message
        end
      end

      context 'min_host_interval' do
        it 'rejects negative intervals' do
          message = 'Invalid min_host_interval: -1'
          expect { LinkChecker.config.min_host_interval = -1 }.to raise_error ArgumentError, message
        end
      end

      context 'max_redirects' do
        it 'rejects negative limits' do
          expect { LinkChecker.config.max_redirects = -1 }.to raise_error ArgumentError, 'Invalid redirect limit: -1'
        end
      end
    end
  end

  describe 'defaults' do
    it 'sets methods' do
      expect(LinkChecker.config.methods).to eq %w[HEAD GET]
    end
    it 'sets user agent' do
        expect(LinkChecker.config.user_agent).to eq "Ruby Link Checker/#{LinkChecker::VERSION}"
    end
    it 'does not set logger' do
        expect(LinkChecker.config.logger).to be nil
    end
    it 'sets retries' do
      expect(LinkChecker.config.retries).to eq 0
    end
    it 'blocks status codes that bot protection commonly returns' do
      expect(LinkChecker.config.blocked_status_codes).to eq [401, 403, 429, 999]
    end
    it 'backs off on rate limits' do
      expect(LinkChecker.config.rate_limit_retries).to eq 2
      expect(LinkChecker.config.rate_limit_status_codes).to eq [429]
      expect(LinkChecker.config.rate_limit_backoff).to eq 1
      expect(LinkChecker.config.max_rate_limit_delay).to eq 30
    end
    it 'does not limit concurrency per host' do
      expect(LinkChecker.config.max_concurrency_per_host).to be_nil
      expect(LinkChecker.config.min_host_interval).to eq 0
    end
    it 'detects challenges' do
      expect(LinkChecker.config.detect_challenges).to be true
    end
  end  
end