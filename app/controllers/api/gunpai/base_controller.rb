module Api
  module Gunpai
    # Device-facing endpoints: a Gunpai node authenticates with its own token in the Authorization header, never with a
    # user session or a token in the URL.
    class BaseController < ApplicationController
      skip_before_action :authenticate_user!
      skip_before_action :require_access_configuration!
      skip_forgery_protection
      wrap_parameters false

      before_action :authenticate_node!
      before_action :parse_payload!

      rescue_from Mongo::Error do |error|
        logger.error("Gunpai API database error: #{error.class}")
        render_error "ฐานข้อมูลขัดข้องชั่วคราว", 503
      end

      private

      attr_reader :current_node, :payload

      # Rails would write a malformed body, picture included, to the debug log. Declaring the body parameters empty keeps
      # it out of params and the log; parse_payload! reads the body itself once the node is known.
      def process_action(*)
        request.request_parameters = {}
        super
      end

      def authenticate_node!
        token = request.headers["Authorization"].to_s[/\ABearer +(\S+)\z/i, 1]
        @current_node = GunpaiNode.authenticate(token)
        render_error "unauthorized", 401 unless @current_node
      end

      def parse_payload!
        body = request.raw_post.dup.force_encoding(Encoding::UTF_8)
        parsed = JSON.parse(body) if body.valid_encoding?
        return @payload = parsed if parsed.is_a?(Hash)

        render_malformed_body
      rescue JSON::ParserError
        render_malformed_body
      end

      # Atomic and unvalidated: a node whose responsible user became invalid must still be able to report.
      def mark_node_seen! = current_node.set(last_seen_at: Time.current)

      # The parser's own message quotes the body, so it is never passed on. 422 and not 400, because the edge repeats a request
      # after any status it does not know, and this body never gets better.
      def render_malformed_body = render_error("เนื้อหาต้องเป็น JSON object", 422)

      def render_error(message, status) = render(json: { error: message }, status:)
    end
  end
end
