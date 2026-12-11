# frozen_string_literal: true

require 'fileutils'
require 'json'
require 'lowevent'
require 'protocol/http'

module Rain
  module Switch
    # Serves each step of the dead man's switch only once the fastest solver could have reached it. Even faster hardware
    # then can't open the switch early through its link. The opening times name every step so they stay out of public.
    module Gate
      TABLE_PATH = 'config/switch-gate.json'
      CLOUDFLARE_PATH = 'functions/switch/steps/[name].js'
      CLOUDFLARE_TEMPLATE_PATH = File.expand_path('cloudflare_gate.js', __dir__)
      STEP_PATH = %r{\A/switch/steps/(\h{32})\.txt\z}

      @table = {}
      @table_mtime = nil

      class << self
        # A step asked for too early goes no further than a 429 that says how long to wait.
        def request(event:)
          name = event.request.path.to_s.split('?').first.to_s[STEP_PATH, 1]
          return unless name

          wait = opens_at(name).to_i - Time.now.to_i
          too_early(wait:) if wait.positive?
        end

        # Step "index" opens after "index + 1" steps of the fastest solver's time from now.
        def write_table(application_path:, names:, step_seconds:)
          now = Time.now.to_i
          table = names.each_with_index.to_h { |name, index| [name, now + ((index + 1) * step_seconds)] }
          path = File.join(application_path, TABLE_PATH)
          FileUtils.mkdir_p(File.dirname(path))
          File.write(path, JSON.generate(table))
        end

        # A Cloudflare Pages Function with the same opening times for sites served without the Raindeer server.
        def write_cloudflare_function(application_path:)
          table = File.read(File.join(application_path, TABLE_PATH))
          path = File.join(application_path, CLOUDFLARE_PATH)
          FileUtils.mkdir_p(File.dirname(path))
          File.write(path, File.read(CLOUDFLARE_TEMPLATE_PATH).sub('{}; // OPENS_AT', "#{table};"))
        end

        private

        # The table is read again when a new build replaces it.
        def opens_at(name)
          path = File.expand_path(TABLE_PATH, Dir.pwd)
          return unless File.exist?(path)

          mtime = File.mtime(path)
          unless mtime == @table_mtime
            @table = JSON.parse(File.read(path))
            @table_mtime = mtime
          end
          @table[name]
        end

        def too_early(wait:)
          headers = Protocol::HTTP::Headers[{ 'content-type' => 'text/plain', 'retry-after' => wait.to_s }]
          body = Protocol::HTTP::Body::Buffered.wrap("This step isn't open yet. Try again in #{wait} seconds.\n")
          response = Low::Events::ResponseEvent.new(response: Protocol::HTTP::Response.new('HTTP/1.1', 429, headers, body))
          response.record { nil }
          response
        end
      end
    end
  end
end
