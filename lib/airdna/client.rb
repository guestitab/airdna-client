module Airdna
  class Client
    API_URL = 'https://api.airdna.co/api/enterprise/v2'.freeze
    RETRY_OPTIONS = {
      max: 3,
      interval: 0.25,
      max_interval: 3,
      interval_randomness: 0.5,
      backoff_factor: 2,
      methods: %i[post],
      exceptions: [Faraday::ConnectionFailed, Faraday::TimeoutError, Timeout::Error, Errno::ETIMEDOUT]
    }.freeze
    MARKET_TYPES = { market: 'market', submarket: 'submarket' }.freeze
    METRICS = {
      nightly: { endpoint: :adr, field: :adr, scale: 1.0, currency: true },
      occupancy: { endpoint: :occupancy, field: :occupancy_rate, scale: 100.0, currency: false },
      revenue: { endpoint: :avg_revenue, field: :revenue, scale: 1.0, currency: true }
    }.freeze
    LISTINGS_NOT_FOUND = 'API-E-019'.freeze

    def initialize(api_key:, default_currency:)
      @default_currency = default_currency
      @connection = Faraday.new(url: API_URL) do |http|
        http.options.open_timeout = 5
        http.options.timeout = 10
        http.request :authorization, 'Bearer', api_key
        http.request :json
        http.request :retry, RETRY_OPTIONS
        yield http if block_given?
        http.response :json, parser_options: { symbolize_names: true }
      end
    end

    def search_markets(latitude:, longitude:)
      payload = post('market/search', lat: latitude, lng: longitude, pagination: { offset: 0, page_size: 5 })

      payload.fetch(:results).map do |market|
        { id: market[:id], name: market[:name], type: market[:type], listing_count: market[:listing_count] }
      end
    end

    def market_metric(market_id:, metric:, num_bedrooms: nil, currency: @default_currency, percentiles: [])
      definition = METRICS.fetch(metric)
      path = "market/#{URI.encode_uri_component(market_id)}/metrics/#{definition.fetch(:endpoint)}"
      params = {
        num_months: 12,
        currency: definition[:currency] ? currency.downcase : nil,
        percentiles: percentiles.empty? ? nil : percentiles,
        filters: num_bedrooms && [{ field: 'bedrooms', type: 'select', value: num_bedrooms }]
      }.compact

      normalize_metrics(post(path, params).fetch(:metrics), definition, percentiles)
    end

    def estimate(latitude:, longitude:, **attributes)
      payload = post(
        'rentalizer/estimate',
        lat: latitude,
        lng: longitude,
        bedrooms: attributes[:num_bedrooms],
        bathrooms: attributes[:num_bathrooms] || 1,
        accommodates: attributes[:num_guests] || 4,
        currency: (attributes[:currency] || @default_currency).downcase
      )

      normalize_estimate(payload)
    end

    def listings(listing_ids:, currency: @default_currency)
      payload = listing_payload(listing_ids, currency)

      {
        listings: payload.fetch(:listings).map { |listing| normalize_listing(listing) },
        failures: payload[:failures]
      }
    end

    private

    def post(path, params)
      response = @connection.post(path, params)

      case response.body
      in { status: { type: 'success' }, payload: Hash => payload } if response.success?
        payload
      else
        raise ApiError, response
      end
    end

    def listing_payload(listing_ids, currency)
      post('listing/bulk/fetch', listing_ids:, currency: currency.downcase)
    rescue ApiError => e
      raise unless e.response_id == LISTINGS_NOT_FOUND && (e.raw_body[:payload] in { listings: Array, failures: Array })

      e.raw_body[:payload]
    end

    def normalize_metrics(rows, definition, percentiles)
      field = definition.fetch(:field)
      scale = definition.fetch(:scale)
      percentile_field = :"#{field}_percentiles"

      rows.map do |row|
        values = row[percentile_field]

        {
          month: month(row),
          value: scaled(row[field], scale),
          percentiles: percentiles.each_with_index.to_h { |percentile, index| [percentile, scaled(values&.[](index), scale)] }
        }
      end
    end

    def month(row)
      Date.strptime(row.fetch(:date), '%Y-%m').month
    end

    def scaled(value, scale)
      value / scale unless value.nil?
    end

    def normalize_estimate(payload)
      details = payload.fetch(:details)
      stats = payload.fetch(:stats)
      future = stats.fetch(:future)

      {
        home: { num_bathrooms: details[:bathrooms], num_guests: details[:accommodates] },
        currency: stats.fetch(:currency).upcase,
        revenue: normalize_revenue(future.fetch(:summary)),
        monthly_revenue: future.fetch(:metrics).map { |row| { month: month(row), revenue: row[:revenue] } },
        comps: payload[:comps].to_a.map { |comp| normalize_comp(comp) }
      }
    end

    def normalize_revenue(summary)
      {
        yearly: summary[:revenue],
        yearly_lower: summary[:revenue_lower],
        yearly_upper: summary[:revenue_upper],
        nightly_average: summary[:adr],
        occupancy: summary[:occupancy]
      }
    end

    def normalize_comp(comp)
      details = comp.fetch(:details)
      summary = comp.fetch(:stats).fetch(:summary)

      {
        id: comp[:property_id],
        title: details[:title],
        image_url: details[:images].first,
        rating: details[:rating],
        reviews: details[:reviews],
        revenue: { yearly: summary[:revenue], occupancy: summary[:occupancy] }
      }
    end

    def normalize_listing(listing)
      details = listing.fetch(:details)

      {
        id: listing[:property_id],
        title: details[:title],
        image_url: details[:images].first,
        num_bedrooms: details[:bedrooms],
        city: listing.dig(:location_area, :city_name),
        coordinates: { latitude: listing.dig(:location, :lat), longitude: listing.dig(:location, :lng) },
        currency: listing.fetch(:currency).upcase,
        market: { id: listing.dig(:market, :id) },
        metrics: normalize_performance(listing.fetch(:metrics)),
        rating: listing.dig(:ratings, :overall_rating)
      }
    end

    def normalize_performance(metrics)
      {
        days_available: metrics[:days_available],
        days_reserved: metrics[:days_reserved],
        nightly_average: metrics[:adr],
        occupancy: scaled(metrics[:occupancy], 100.0),
        yearly_revenue: metrics[:revenue]
      }
    end
  end
end
