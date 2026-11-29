# frozen_string_literal: true

require_relative 'request_header'

module Rain
  # The cookie a visitor's chosen language is kept in, like locale=en-US, as an app's language menu sets it.
  LOCALE_COOKIE = 'locale'

  # Who a response is for: the language it's written in and the region its visitor is in, which can differ, like an
  # American reading the Australian site. The language is the one the visitor chose, by their locale cookie, or else the
  # site's when config.yaml sets it, or else the visitor's Accept-Language among the translations there are, or else the
  # site's own. The region is the site's, or else the country a CDN like Cloudflare found them in.
  Locale = Data.define(:language, :region) do
    def self.from_request(request, site:)
      region = site.region || cloudflare_country(request)
      language = chosen_language(request, site:)
      language ||= site.language if site.fixed_language?
      return of(language, region) if language

      accept_language = RequestHeader.joined(request, 'accept-language')
      language = Translations.negotiate(accept_language: (accept_language unless accept_language&.strip&.empty?), default: site.language)
      of(language, region)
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

    # The visitor's country by Cloudflare's CF-IPCountry header, or nil when there's none to go by, like XX for one it
    # can't place or T1 for one using Tor.
    def self.cloudflare_country(request)
      code = RequestHeader.first(request, 'cf-ipcountry')
      return nil if code.nil?

      code = code.to_s.upcase
      code if code.match?(/\A[A-Z]{2}\z/) && !%w[XX T1].include?(code)
    end
  end
end
