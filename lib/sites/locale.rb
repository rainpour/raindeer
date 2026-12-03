# frozen_string_literal: true

require_relative 'request_header'

module Rain
  # The cookie a visitor's chosen language is kept in, like locale=en-US, as an app's language menu sets it.
  LOCALE_COOKIE = 'locale'
  # The cookie a visitor's chosen country is kept in, like country=US, as an app's country menu sets it.
  REGION_COOKIE = 'country'

  # Who a response is for: the language it's written in and the region its visitor is in, which can differ, like an
  # American reading the Australian site. The language is the one the visitor chose, by their locale cookie, or else the
  # site's when config.yaml sets it, or else the visitor's Accept-Language among the translations there are, or else the
  # site's own. The region is the site's, or else the country the visitor chose by their country cookie, or else the one
  # a CDN like Cloudflare found them in, or else their language's, like US for en-US.
  Locale = Data.define(:language, :region) do
    def self.from_request(request, site:)
      language = language_of(request, site:)
      region = site.region || chosen_region(request) || cloudflare_country(request) || language[/-([A-Za-z]{2})\z/, 1]&.upcase
      of(language, region)
    end

    def self.language_of(request, site:)
      language = chosen_language(request, site:)
      language ||= site.language if site.fixed_language?
      return language if language

      accept_language = RequestHeader.joined(request, 'accept-language')
      Translations.negotiate(accept_language: (accept_language unless accept_language&.strip&.empty?), default: site.language)
    end

    # A locale is a value, so each one is made once rather than for every request. There are only so many, as its
    # language is one there's a translation for or a site's, and its region is a site's or a two letter country code.
    def self.of(language, region)
      @locales ||= {}
      (@locales[language] ||= {})[region] ||= new(language:, region:)
    end

    # The language a visitor chose, by their locale cookie, when it's the site's own or one there's a translation for, like
    # en-US, or else nil. A language like en-AU on a site without it is the templates' own, en.
    def self.chosen_language(request, site:)
      chosen = cookie(request, LOCALE_COOKIE)
      return if chosen.nil? || chosen.empty?
      return site.language if chosen.casecmp?(site.language)

      Translations.requested_locale(accept_language: chosen, locales: [Translations.source_locale, *Antlers::Translations.locales])
    end

    # A cookie's value, from the Cookie header, which HTTP/2 can send as more than one.
    def self.cookie(request, name)
      cookies = RequestHeader.joined(request, 'cookie')
      return if cookies.nil?

      pair = cookies.split(/[;,]\s*/).find { |each| each.start_with?("#{name}=") }
      pair&.delete_prefix("#{name}=")
    end

    # The country a visitor chose, by their country cookie, or else nil.
    def self.chosen_region(request)
      country_code(cookie(request, REGION_COOKIE))
    end

    # The visitor's country by Cloudflare's CF-IPCountry header, or nil when there's none to go by.
    def self.cloudflare_country(request)
      country_code(RequestHeader.first(request, 'cf-ipcountry'))
    end

    # A two letter country code in capitals, or nil for anything else, like XX for a country Cloudflare can't place or
    # T1 for a visitor using Tor.
    def self.country_code(code)
      code = code.to_s.upcase
      code if code.match?(/\A[A-Z]{2}\z/) && !%w[XX T1].include?(code)
    end
  end
end
