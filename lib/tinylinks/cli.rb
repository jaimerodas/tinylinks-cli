# frozen_string_literal: true

require "thor"

module Tinylinks
  class CLI < Thor
    def self.exit_on_failure?
      true
    end

    class_option :help, aliases: "-h", type: :boolean, desc: "Show help for a command"
    class_option :no_color, type: :boolean, default: false, desc: "Disable color output"

    no_commands do
      def invoke_command(command, *args)
        if options[:help]
          CLI.command_help(shell, command.name)
          return
        end
        super
      rescue Client::ApiError => e
        handle_api_error(e)
      end
    end

    desc "login", "Authenticate with TinyLinks"
    method_option :force, type: :boolean, default: false, desc: "Authenticate again even if credentials exist"
    method_option :no_browser, type: :boolean, default: false, desc: "Print the authorization URL instead of opening it"
    def login
      auth = Auth.new
      if auth.logged_in? && !options[:force]
        say "Already logged in. Use --force to authenticate again."
        return
      end

      say "Starting device authorization as #{Auth.client_name}..."
      auth.login do |event, url|
        next unless event == :open_browser

        if options[:no_browser]
          say "Visit this URL to authorize: #{url}"
        else
          say "Opening browser for authorization..."
          say "If it doesn't open, visit: #{url}"
          system("open", url)
        end
      end
      say "Login successful!"
    rescue RuntimeError => e
      say_error error_colorizer.red("Login failed: #{e.message}")
      exit 1
    end

    desc "logout", "Remove stored credentials"
    def logout
      Auth.new.logout
      say "Logged out."
    end

    desc "list", "List links"
    method_option :tags, type: :string, desc: "Filter by tags (comma-separated)"
    method_option :filter, type: :string, enum: %w[visited unvisited],
      desc: "Filter by visit status: visited or unvisited"
    method_option :sort, type: :string, enum: %w[newest oldest most_visited least_visited],
      desc: "Sort order: newest (default), oldest, most_visited, least_visited"
    method_option :page, type: :numeric, desc: "Page number"
    def list
      params = {}
      params[:tags] = options[:tags] if options[:tags]
      params[:filter] = options[:filter] if options[:filter]
      params[:sort] = options[:sort] if options[:sort]
      params[:page] = options[:page] if options[:page]
      data = client.get("/links", params)
      say formatter.link_list(data)
    end

    desc "show ID", "Show a link"
    def show(id)
      data = client.get("/links/#{id}")
      say formatter.link(data["link"])
    end

    desc "add URL", "Add a new link"
    method_option :title, type: :string, desc: "Link title"
    method_option :description, type: :string, desc: "Link description"
    method_option :tags, type: :string, desc: "Tags (comma-separated)"
    def add(url)
      body = {url: url}
      body[:title] = options[:title] if options[:title]
      body[:description] = options[:description] if options[:description]
      body[:tags] = options[:tags].split(",").map(&:strip) if options[:tags]
      data = client.post("/links", body)
      say formatter.link(data["link"])
    end

    desc "edit ID", "Edit a link"
    method_option :title, type: :string, desc: "Link title"
    method_option :description, type: :string, desc: "Link description"
    method_option :tags, type: :string, desc: "Tags (comma-separated)"
    def edit(id)
      body = {}
      body[:title] = options[:title] if options[:title]
      body[:description] = options[:description] if options[:description]
      body[:tags] = options[:tags].split(",").map(&:strip) if options[:tags]

      if body.empty?
        say_error error_colorizer.red("No changes specified. Use --title, --description, or --tags.")
        exit 1
      end

      data = client.patch("/links/#{id}", body)
      say formatter.link(data["link"])
    end

    desc "search QUERY", "Search links"
    method_option :page, type: :numeric, desc: "Page number"
    def search(query)
      params = {q: query}
      params[:page] = options[:page] if options[:page]
      data = client.get("/search", params)
      say formatter.link_list(data)
    end

    desc "tags", "List all tags"
    method_option :sort, type: :string, desc: "Sort order: name (default) or popularity"
    def tags
      params = {}
      params[:sort_by] = options[:sort] if options[:sort]
      data = client.get("/tags", params)
      say formatter.tags(data)
    end

    desc "untagged", "List links without tags"
    method_option :page, type: :numeric, desc: "Page number"
    def untagged
      params = {}
      params[:page] = options[:page] if options[:page]
      data = client.get("/untagged", params)
      say formatter.link_list(data)
    end

    desc "version", "Show version"
    def version
      say "tinylinks #{VERSION}"
    end

    private

    def handle_api_error(error)
      body = error.body.is_a?(Hash) ? error.body : {}

      if body["errors"]
        say_error error_formatter.errors(body)
      else
        # A rejected token is a dead token — drop it so `login` doesn't insist
        # we're already logged in.
        Auth.new.logout if body["error"] == "unauthorized"
        say_error error_colorizer.red(api_error_message(error, body))
      end

      exit 1
    end

    def api_error_message(error, body)
      case body["error"]
      when "unauthorized"
        "Your credentials are no longer valid. Run `tinylinks login` to sign in again."
      when "insufficient_scope"
        scope = body["required_scope"]
        needs = scope ? " (it needs the `#{scope}` scope)" : ""
        "This token isn't allowed to do that#{needs}. Run `tinylinks login` for a full access token."
      when "not_found"
        "Not found."
      when "invalid_request"
        "The server rejected the request."
      when "invalid_scope"
        "The server rejected the requested scopes."
      else
        error.message
      end
    end

    def client
      @client ||= begin
        token = Auth.new.token
        unless token
          say_error error_colorizer.red("Not logged in. Run `tinylinks login` first.")
          exit 1
        end
        Client.new(token: token)
      end
    end

    def formatter
      @formatter ||= Formatter.new(color: color_enabled?($stdout))
    end

    def error_formatter
      @error_formatter ||= Formatter.new(color: color_enabled?($stderr))
    end

    def error_colorizer
      @error_colorizer ||= Colorizer.new(enabled: color_enabled?($stderr))
    end

    def say_error(message)
      $stderr.puts message
    end

    def color_enabled?(io)
      !options[:no_color] && io.tty? && ENV["NO_COLOR"].nil?
    end
  end
end
