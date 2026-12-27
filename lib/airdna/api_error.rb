module Airdna
  class ApiError < StandardError
    attr_reader :response, :raw_body, :status, :response_id

    def initialize(response)
      @response = response
      @raw_body = response.body
      @status = response.status

      if raw_body in { status: Hash => envelope }
        @response_id = envelope[:response_id]
        message = envelope[:message]
      end

      super(present_text(message) || present_text(raw_body) || status.to_s)
    end

    private

    def present_text(value)
      text = value.to_s
      text unless text.strip.empty?
    end
  end
end
