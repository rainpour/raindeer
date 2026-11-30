# frozen_string_literal: true

require 'antlers/translations'
require 'yaml'

module Rain
  # Loads config/translations.yaml into Antlers and picks a request's locale from its Accept-Language header.
  # The "source_locale" config option is the language templates are written in, used when no other language is requested.
  # A node translates with it too, as Translations, so only this module knows the template engine does the translating.
  module Translations
    DEFAULT_SOURCE_LOCALE = 'en'

    module_function

    # A string or symbol in the request's locale, like Rezepte for "Recipes" in German, or as it is without a translation.
    def translate(value, locale: self.locale)
      Antlers::Translations.translate(value, locale:)
    end

    # The request's locale, like en-US, or nil outside a request.
    def locale
      Antlers::Translations.locale
    end

    # The locales there are translations for, like en-US and de.
    def locales
      Antlers::Translations.locales
    end

    def load(file_path = File.expand_path('config/translations.yaml', Dir.pwd), source_locale: nil)
      @source_locale = (source_locale || DEFAULT_SOURCE_LOCALE).to_s
      @loaded = nil
      return unless File.exist?(file_path)

      @loaded = YAML.safe_load_file(file_path)
      Antlers::Translations.load(@loaded)
    end

    # Layers overrides onto the loaded file's symbols and reloads so {:name} shows the override. Each call starts from
    # the file again so an override left out goes back to the file's text. Overrides last until the next load.
    def override_symbols(overrides)
      return unless @loaded

      symbols = (@loaded['symbols'] || {}).merge(overrides.transform_keys(&:to_s).transform_values(&:to_s))
      Antlers::Translations.load(@loaded.merge('symbols' => symbols))
    end

    # The file's own symbols by name before any overrides.
    def symbols
      (@loaded && @loaded['symbols']) || {}
    end

    def source_locale
      @source_locale || DEFAULT_SOURCE_LOCALE
    end

    # The templates' own language can be requested too, so "en,es;q=0.5" renders English templates as written. Without a
    # language there's a translation for, it's the default, like a site's own language.
    def negotiate(accept_language:, locales: Antlers::Translations.locales, default: source_locale)
      return default if accept_language.nil?

      locales = [source_locale, *locales.reject { it.casecmp?(source_locale) }]

      requested_locale(accept_language:, locales:) || default
    end

    # The first language in "es-ES,es;q=0.9,en;q=0.8" that has a locale, preferring higher "q" values.
    def requested_locale(accept_language:, locales:)
      return nil if accept_language.nil?

      languages(accept_language:).each do |language|
        tag = language.downcase
        locale = locales.find { it.downcase == tag } || locales.find { it.downcase == tag.split('-').first }
        return locale if locale
      end

      nil
    end

    def languages(accept_language:)
      languages = accept_language.split(',').map { |part| language(part:) }
      languages = languages.reject { |language, q| language.empty? || language == '*' || q <= 0 }

      languages.sort_by.with_index { |(_, q), index| [-q, index] }.map(&:first)
    end

    # "es;q=0.9" => ['es', 0.9]
    def language(part:)
      language, *params = part.split(';').map(&:strip)
      q = params.find { it.start_with?('q=') }&.delete_prefix('q=')

      [language.to_s, q ? q.to_f : 1.0]
    end
  end
end
