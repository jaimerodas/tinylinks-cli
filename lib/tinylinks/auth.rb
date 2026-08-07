# frozen_string_literal: true

require "json"
require "fileutils"
require "time"
require "socket"

module Tinylinks
  class Auth
    CREDENTIALS_DIR = File.join(Dir.home, ".config", "tinylinks")
    CREDENTIALS_FILE = File.join(CREDENTIALS_DIR, "credentials.json")

    # The server requires a name on every device authorization: it's shown on
    # the approval screen and stored on the token, so tokens are tellable apart
    # at /settings/access. Machine name included so two laptops don't collide.
    def self.client_name
      host = begin
        Socket.gethostname.to_s.split(".").first
      rescue StandardError
        nil
      end

      host.nil? || host.empty? ? "tinylinks CLI" : "tinylinks CLI (#{host})"
    end

    def initialize(client: Client.new)
      @client = client
    end

    # No scopes are requested, which yields a full access token — the CLI
    # reaches every endpoint.
    def login
      grant = @client.post("/device_authorizations", {client_name: self.class.client_name})
      yield(:open_browser, grant["verification_url"]) if block_given?

      poll_for_token(grant["device_code"], grant["interval"], grant["expires_in"])
    end

    # The server slides a token's expiry 90 days out on every use, so the
    # expiry we stored at login is only a floor — a token in regular use never
    # expires. The server is the authority: keep using it until it says 401.
    def token
      credentials["token"]
    end

    def expires_at
      value = credentials["expires_at"]
      Time.parse(value) if value
    rescue ArgumentError
      nil
    end

    def save_token(token, expires_at)
      FileUtils.mkdir_p(CREDENTIALS_DIR)
      File.write(CREDENTIALS_FILE, JSON.generate(token: token, expires_at: expires_at))
    end

    def logged_in?
      !token.nil?
    end

    def logout
      File.delete(CREDENTIALS_FILE) if File.exist?(CREDENTIALS_FILE)
    end

    private

    def credentials
      return {} unless File.exist?(CREDENTIALS_FILE)

      JSON.parse(File.read(CREDENTIALS_FILE))
    rescue JSON::ParserError
      {}
    end

    def poll_for_token(device_code, interval, expires_in)
      deadline = Time.now + expires_in

      loop do
        sleep(interval)
        raise "Authorization expired" if Time.now >= deadline

        response = @client.post("/device_authorizations/token", {device_code: device_code})
        save_token(response["token"], response["expires_at"])
        return response["token"]
      rescue Client::ApiError => e
        case e.body["error"]
        when "authorization_pending"
          next
        when "access_denied"
          raise "Authorization denied by user"
        when "expired_token"
          raise "Authorization expired"
        else
          raise
        end
      end
    end
  end
end
