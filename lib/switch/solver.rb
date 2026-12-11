# frozen_string_literal: true

require 'fileutils'
require 'json'
require 'net/http'

module Rain
  module Switch
    # Follows a switch's chain from its link with the native helper then writes its secrets to a folder. Progress is
    # saved after each step so solving can stop and carry on.
    module Solver
      START_DATA = %r{<script id="start" type="application/json">(.*?)</script>}

      class << self
        def solve(link:, output_path:, output: $stdout)
          start = JSON.parse(read_file(link)[START_DATA, 1], symbolize_names: true)
          progress_path = File.join(Switch.home_path, 'solving', "#{start[:start]}.json")
          step_index, step_start = load_progress(progress_path, start)

          Chain.open_chain(start[:step_length]) do |hash_chain|
            while step_index < start[:step_count]
              output.print "\rStep #{step_index + 1} of #{start[:step_count]}"
              step_end = hash_chain.call(step_start)
              contents = read_file(link, "steps/#{Switch.step_name(step_end)}.txt")
              step_index += 1
              return write_secrets(step_end:, contents:, output_path:, progress_path:, output:) if step_index == start[:step_count]

              step_start = Switch.xor_bytes([contents].pack('H*'), Switch.label_hash('next', step_end))
              save_progress(progress_path, step_index, step_start)
            end
          end
        end

        private

        def decrypt_secrets(step_end:, contents:)
          locked = JSON.parse(contents, symbolize_names: true)
          data = locked[:data].unpack1('m0')
          cipher = OpenSSL::Cipher.new('aes-256-gcm').decrypt
          cipher.key = Switch.label_hash('key', step_end)
          cipher.iv = [locked[:iv]].pack('H*')
          cipher.auth_tag = data[-16..]
          JSON.parse(cipher.update(data[0...-16]) + cipher.final, symbolize_names: true)
        end

        def load_progress(progress_path, start)
          return [0, [start[:start]].pack('H*')] unless File.exist?(progress_path)

          progress = JSON.parse(File.read(progress_path), symbolize_names: true)
          [progress[:step_index], [progress[:step_start]].pack('H*')]
        end

        def save_progress(progress_path, step_index, step_start)
          FileUtils.mkdir_p(File.dirname(progress_path), mode: 0o700)
          File.write(progress_path, JSON.generate(step_index:, step_start: step_start.unpack1('H*')), perm: 0o600)
        end

        def write_secrets(step_end:, contents:, output_path:, progress_path:, output:)
          secrets = decrypt_secrets(step_end:, contents:)
          folder = File.expand_path(output_path)

          secrets.each do |secret|
            file_path = File.expand_path(secret[:name], folder)
            raise SwitchError, "A secret's name leaves the folder: #{secret[:name]}" unless file_path.start_with?("#{folder}/")

            FileUtils.mkdir_p(File.dirname(file_path))
            File.binwrite(file_path, secret[:data].unpack1('m0'))
          end
          FileUtils.rm_f(progress_path)
          output.puts "\nUnlocked #{secrets.size} secret(s) into #{output_path}"
          secrets.size
        end

        # A link is the page's web address or, for testing, its file. Other files are relative to the page.
        def read_file(link, relative_path = nil)
          return read_url(URI.join(link, relative_path.to_s)) if link.match?(%r{\Ahttps?://})

          file_path = link
          file_path = File.expand_path(relative_path, File.dirname(link)) if relative_path
          raise SwitchError, 'The switch was reset by a new build so this chain has ended.' unless File.exist?(file_path)

          File.read(file_path)
        end

        # A step that hasn't opened yet says how long to wait for it.
        def read_url(uri)
          response = Net::HTTP.get_response(uri)
          while response.is_a?(Net::HTTPTooManyRequests)
            sleep Integer(response['retry-after'], 10)
            response = Net::HTTP.get_response(uri)
          end
          raise SwitchError, 'The switch was reset by a new build so this chain has ended.' if response.is_a?(Net::HTTPNotFound)
          raise SwitchError, "Could not load #{uri}: #{response.code}" unless response.is_a?(Net::HTTPSuccess)

          response.body
        end
      end
    end
  end
end
