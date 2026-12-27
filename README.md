# airdna-client

Ruby client for the AirDNA Enterprise v2 API. Find a rental market by location, compare monthly performance, and use a Rentalizer forecast to look up comparable listings.

## Installation

Requires Ruby 4.0+ and an AirDNA Enterprise API key.

```sh
bundle add airdna-client
```

Set `AIRDNA_API_KEY` in your environment. The examples below share a client and a location in Lisbon.

```ruby
require 'airdna-client'

client = Airdna::Client.new(
  api_key: ENV.fetch('AIRDNA_API_KEY'),
  default_currency: 'EUR'
)
location = { latitude: 38.7223, longitude: -9.1393 }
```

## Compare monthly market performance

`search_markets` requests up to five matches. Each result includes `:id`, `:name`, `:type` and `:listing_count`. Results can include submarkets, so select a `market` by type rather than taking the first row.

```ruby
begin
  matches = client.search_markets(**location)
  market = matches.find { |match| match[:type] == 'market' }

  if market
    rows = client.market_metric(
      market_id: market.fetch(:id), metric: :occupancy,
      num_bedrooms: 2, percentiles: [0.75, 0.9]
    )
    rows.each do |row|
      p [market[:name], row[:month], row[:value], row[:percentiles][0.75]]
    end
  else
    warn 'No market found at this location'
  end
rescue Airdna::ApiError => e
  warn "AirDNA HTTP #{e.status} (#{e.response_id}): #{e.message}"
  raise
end
```

`market_metric` requests 12 months of `:occupancy`, `:nightly` (average daily rate), or `:revenue` (average revenue). Omit `num_bedrooms` for all bedroom counts. Pass `currency: 'USD'` to override the default for monetary metrics, estimates, or listings.

The client returns the rows AirDNA supplies, without filling gaps. `:month` is an integer from 1 to 12 **without a year**. `:percentiles` is keyed by the requested numbers, not their array positions. For example, `row[:percentiles][0.75]` is the 75th percentile, not necessarily 75% occupancy. A missing measurement is `nil`; zero is a real value.

## Estimate revenue and inspect comparable listings

Rentalizer defaults to one bathroom and four guests. Use `num_bathrooms:` and `num_guests:` to override them.

```ruby
forecast = client.estimate(**location, num_bedrooms: 2)
p forecast[:revenue].slice(:yearly, :yearly_lower, :yearly_upper, :nightly_average)
forecast[:monthly_revenue].each do |row|
  p [row[:month], row[:revenue], forecast[:currency]]
end

ids = forecast[:comps].filter_map { |comp| comp[:id] }
unless ids.empty?
  result = client.listings(listing_ids: ids)
  result[:listings].each do |listing|
    p [listing[:title], listing[:city], listing.dig(:metrics, :occupancy)]
  end
  Array(result[:failures]).each { |id| warn "Unavailable listing: #{id}" }
end
```

When AirDNA omits comparables, `:comps` is empty. Check `:failures` even when `listings` returns normally. For AirDNA error `API-E-019`, the client returns the available listings and failed IDs if both arrays are present, even on HTTP 404.

Check the source before comparing occupancy values:

| Source | Occupancy units |
|---|---|
| `market_metric(metric: :occupancy, …)` values and percentiles | Fraction (`0.75` means 75% occupied) |
| `listings` → `:metrics` → `:occupancy` | Fraction |
| `estimate` → `:revenue` → `:occupancy`, including each comparable's revenue | As supplied by Rentalizer, without conversion |

## Errors and retries

Other HTTP failures and AirDNA error responses (even on HTTP 200) raise `Airdna::ApiError`. In addition to the fields shown above, `response` holds the Faraday response and `raw_body` holds its body, parsed for JSON responses.

The client retries connection failures and timeouts up to three times, then propagates the transport exception. It does not retry HTTP status codes, including 429. The connection and request timeouts default to 5 and 10 seconds per attempt, respectively.

For a shared request budget, pass a block to `Airdna::Client.new` and register Faraday middleware on the yielded connection. It runs **on each attempt**, including retries. The [client spec](spec/airdna/client_spec.rb) shows how to count them without making live requests.

## Testing

From a checkout, run:

```sh
bundle install
bundle exec rspec
```

The specs use WebMock and require no AirDNA credentials.
