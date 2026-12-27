require 'airdna-client'
require 'webmock/rspec'

RSpec.describe Airdna::Client do
  let(:client) { described_class.new(api_key: 'test-key', default_currency: 'EUR') }
  let(:url) { 'https://api.airdna.co/api/enterprise/v2' }
  let(:headers) { { 'Content-Type' => 'application/json' } }

  def success(payload)
    { status: 200, headers:, body: JSON.generate(status: { type: 'success' }, payload:) }
  end

  describe '#search_markets' do
    subject(:markets) { client.search_markets(latitude: 1.2, longitude: 3.4) }

    let(:path) { "#{url}/market/search" }

    context 'when the first request fails at the transport layer' do
      let(:attempts) { [] }
      let(:client) do
        ledger = attempts
        budget = Class.new(Faraday::Middleware) do
          define_method(:on_request) { |env| ledger << env.url.path }
        end

        described_class.new(api_key: 'test-key', default_currency: 'EUR') { |http| http.use budget }
      end

      before do
        stub_const('Airdna::Client::RETRY_OPTIONS', described_class::RETRY_OPTIONS.merge(interval: 0))
        stub_request(:post, path)
          .with(headers: { 'Authorization' => 'Bearer test-key' }, body: { lat: 1.2, lng: 3.4, pagination: { offset: 0, page_size: 5 } })
          .to_raise(Faraday::ConnectionFailed.new('connection failed')).then.to_return(success(results: [{ id: '1', type: 'market' }]))
      end

      it 'charges the injected budget on both attempts with the same credentials and JSON payload' do
        expect(markets).to eq([{ id: '1', name: nil, type: 'market', listing_count: nil }])
        expect(WebMock).to have_requested(:post, path).twice
        expect(attempts).to eq(['/api/enterprise/v2/market/search', '/api/enterprise/v2/market/search'])
      end
    end

    context 'when the API returns a rate limit' do
      let(:body) { { status: { type: 'error', message: 'rate limited', response_id: 'API-E-429' } } }

      before { stub_request(:post, path).to_return(status: 429, headers:, body: JSON.generate(body)) }

      it 'retains the status, response, error id and body without retrying' do
        expect { markets }.to raise_error(Airdna::ApiError, 'rate limited') do |error|
          expect(error).to have_attributes(status: 429, response_id: 'API-E-429', raw_body: body, response: have_attributes(status: 429))
        end
        expect(WebMock).to have_requested(:post, path).once
      end
    end

    context 'when the listing-only error code is returned by market search' do
      before do
        body = { status: { type: 'error', message: 'not tracked', response_id: 'API-E-019' }, payload: { results: [] } }
        stub_request(:post, path).to_return(status: 200, headers:, body: JSON.generate(body))
      end

      it { expect { markets }.to raise_error(Airdna::ApiError, 'not tracked') }
    end

    context 'when a successful status lacks the payload' do
      before { stub_request(:post, path).to_return(status: 200, headers:, body: JSON.generate(status: { type: 'success' })) }

      it { expect { markets }.to raise_error(Airdna::ApiError) }
    end

    context 'when the response has no envelope' do
      before { stub_request(:post, path).to_return(status: 401, body: 'Unauthorized') }

      it { expect { markets }.to raise_error(Airdna::ApiError, 'Unauthorized') }
    end

    context 'when the status is not an envelope' do
      let(:body) { { status: 'unavailable' } }

      before { stub_request(:post, path).to_return(status: 503, headers:, body: JSON.generate(body)) }

      it 'preserves the response instead of reading error fields from the status string' do
        expect { markets }.to raise_error(Airdna::ApiError) do |error|
          expect(error).to have_attributes(status: 503, response_id: nil, raw_body: body)
        end
      end
    end

    context 'when the HTTP failure has an empty body' do
      before { stub_request(:post, path).to_return(status: 502, body: '') }

      it { expect { markets }.to raise_error(Airdna::ApiError, '502') }
    end
  end

  describe '#listings' do
    subject(:listings) { client.listings(listing_ids: ['abnb_123']) }

    let(:status) { { type: 'error', response_id: 'API-E-019', message: 'not tracked' } }
    let(:payload) { { listings: [], failures: ['abnb_123'] } }

    before do
      stub_request(:post, "#{url}/listing/bulk/fetch")
        .with(body: { listing_ids: ['abnb_123'], currency: 'eur' })
        .to_return(status: 404, headers:, body: JSON.generate(status:, payload:))
    end

    it { is_expected.to eq(listings: [], failures: ['abnb_123']) }

    context 'when the error contains no valid listing payload' do
      let(:payload) { {} }

      it { expect { listings }.to raise_error(Airdna::ApiError, 'not tracked') }
    end

    context 'with another vendor error' do
      let(:status) { super().merge(response_id: 'API-E-040') }

      it { expect { listings }.to raise_error(Airdna::ApiError, 'not tracked') }
    end
  end

  describe '#market_metric' do
    context 'with sparse occupancy percentiles' do
      before do
        rows = [{ date: '2026-01', occupancy_rate: 0, occupancy_rate_percentiles: [75] }, { date: '2026-02' }]
        stub_request(:post, "#{url}/market/123/metrics/occupancy")
          .with(body: { num_months: 12, percentiles: [0.75, 0.9] })
          .to_return(success(metrics: rows))
      end

      it 'preserves zero and nil, scaling the reported percentiles' do
        rows = client.market_metric(market_id: '123', metric: :occupancy, percentiles: [0.75, 0.9])

        expect(rows).to eq(
          [
            { month: 1, value: 0.0, percentiles: { 0.75 => 0.75, 0.9 => nil } },
            { month: 2, value: nil, percentiles: { 0.75 => nil, 0.9 => nil } }
          ]
        )
      end
    end

    context 'without optional filters' do
      before do
        stub_request(:post, "#{url}/market/123/metrics/avg_revenue")
          .with(body: { num_months: 12, currency: 'eur' })
          .to_return(success(metrics: [{ date: '2026-01', revenue: 87.3 }]))
      end

      it 'requests monetary values in the configured currency without filters or percentiles' do
        expect(client.market_metric(market_id: '123', metric: :revenue)).to eq([{ month: 1, value: 87.3, percentiles: {} }])
      end
    end
  end

  describe '#estimate' do
    before do
      payload = {
        details: { bathrooms: 1, accommodates: 4, bedrooms: 2, title: 'Example home' },
        stats: { currency: 'eur', future: { summary: { adr: 99, revenue: 30_000 }, metrics: [{ date: '2026-11', revenue: 2000 }] } }
      }
      stub_request(:post, "#{url}/rentalizer/estimate")
        .with(body: { lat: 1.2, lng: 3.4, bedrooms: 2, bathrooms: 1, accommodates: 4, currency: 'eur' })
        .to_return(success(payload))
    end

    it 'uses the default occupancy and bathroom count and accepts a forecast without comps' do
      expect(client.estimate(latitude: 1.2, longitude: 3.4, num_bedrooms: 2)).to include(
        home: { num_bathrooms: 1, num_guests: 4 }, currency: 'EUR', comps: [],
        revenue: include(yearly: 30_000, nightly_average: 99), monthly_revenue: [{ month: 11, revenue: 2000 }]
      )
    end
  end
end
