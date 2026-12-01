# frozen_string_literal: true

require 'lowevent'

require_relative 'events/route_event'
require_relative 'events/wildcard_event'
require_relative 'http'
require_relative 'route'
require_relative 'trie'
require_relative '../translations/translations'
require_relative 'events/sites'
require_relative '../app/app'

module Rain
  # Defines routes and routes requests to a matching route event.
  class Router
    include LowType
    include Observers
    include Low::Events
    include Low::Types
    include Rain::HTTP

    attr_reader :routes, :trie

    def initialize
      @current_level = []
      @routes = {}
      @trie = Trie.new(handled_only: true)
    end

    def route(value, &block)
      path, verbs = Route.decode(value:)

      @current_level << path
      path = @current_level.join

      route = Route.new(path:, verbs:)
      @routes[path] = route
      @trie.merge(route:)

      block.call if block_given?

      @current_level.pop
    end

    # Forgets every route but these paths, like the app's when it's loaded again, and keeps the rest in their order.
    def keep_routes(paths)
      @routes = @routes.slice(*paths)
      @trie = Trie.new(handled_only: true)
      @routes.each_value { |route| @trie.merge(route:) }
    end

    # A route for each HTTP verb, like "put '/path'".
    VERBS.each do |verb|
      define_method(verb) do |path, &block|
        route(verb => path, &block)
      end
    end

    def request(event: RequestEvent)
      App.serving { respond_in_context(request: event.request) }
    end

    private

    def respond_in_context(request:)
      site = Rain::Site.from_request(request)
      locale = Rain::Locale.from_request(request, site:).language

      # Cached components are kept apart by site, as each links back to its own and can show other things.
      response_event = Antlers::ComponentCache.with_context(site.host) do
        Antlers::Translations.with_locale(locale) { respond(request:) }
      end
      language_headers(response: response_event.response, locale:) if response_event.is_a?(ResponseEvent)

      response_event
    end

    def language_headers(response:, locale:)
      return unless response
      return if Antlers::Translations.locales.empty?

      headers = response.headers
      headers.add('vary', 'accept-language')
      headers.add('content-language', locale) unless headers.include?('content-language')
    end

    def respond(request:)
      response_event = nil

      # The last route event will render a response event which we want to return to the request event.
      @trie.match(request:).each do |route_event|
        response_event = route_event.take
      end
      return response_event if response_event

      wildcard = @routes[Events::WildcardEvent::KEY]
      if wildcard
        route = Route.new(path: Events::Query.path(request), verbs: wildcard.verbs)
        action = :render
        action = :receive if request.body
        wildcard_event = Events::WildcardEvent.take(key: Events::WildcardEvent::KEY, action:, route:, request:)
        return wildcard_event if wildcard_event
      end

      StatusEvent.take(status: Status[404], request:)
    end
  end
end
