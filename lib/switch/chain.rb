# frozen_string_literal: true

require 'digest'
require 'fileutils'

module Rain
  module Switch
    # Runs the native chain helper which is compiled the first time it's needed.
    module Chain
      SOURCE_PATH = File.expand_path('chain.c', __dir__)

      class << self
        # How many iterations a second one core of this computer runs.
        def speed
          Integer(`#{binary_path} speed`, 10)
        end

        # Yields a function that runs each start's chain for the length and returns its end, all on one core.
        def open_chain(length)
          IO.popen([binary_path, 'chain', length.to_s], 'r+') do |io|
            yield(lambda do |start|
              io.puts(start.unpack1('H*'))
              [io.gets.strip].pack('H*')
            end)
          end
        end

        def binary_path
          source = File.read(SOURCE_PATH)
          path = File.join(Switch.home_path, 'bin', "chain-#{Digest::SHA256.hexdigest(source)[0, 12]}")
          compile_binary(path) unless File.exist?(path)
          path
        end

        private

        def compile_binary(path)
          FileUtils.mkdir_p(File.dirname(path))
          libraries = []
          libraries << '-lcrypto' unless RUBY_PLATFORM.include?('darwin')
          compiled = system('cc', '-O3', '-Wno-deprecated-declarations', SOURCE_PATH, '-o', path, *libraries)
          raise SwitchError, 'Could not compile the chain helper. Install a C compiler like Xcode Command Line Tools.' unless compiled
        end
      end
    end
  end
end
