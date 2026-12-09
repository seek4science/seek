require 'open3'

module Git
  # Wraps `git upload-pack --stateless-rpc` to serve the server side of git's "Smart HTTP" protocol (clone/fetch only)
  # for a SEEK-managed repository.
  #
  # Only the refs in `visible_refs` (plus HEAD) are advertised to the client. Everything else under `refs/` is hidden
  # via `uploadpack.hideRefs`, and fetching unadvertised objects by SHA is disabled, so commits that are only reachable
  # from hidden refs cannot be fetched. Commits that are ancestors of a visible ref are, of course, still part of the
  # history the client receives.
  #
  # Protocol v2 is deliberately not offered (GIT_PROTOCOL is not passed through), because v2 `fetch` does not check
  # that requested objects are reachable from advertised refs. Clients transparently fall back to v0.
  class UploadPack
    class Error < StandardError; end

    SERVICE = 'git-upload-pack'.freeze
    CHUNK_SIZE = 64.kilobytes

    attr_reader :repository, :visible_refs

    def initialize(repository, visible_refs:)
      @repository = repository
      @visible_refs = visible_refs.compact.uniq
    end

    # Response body for `GET info/refs?service=git-upload-pack`.
    def advertise_refs
      out, err, status = Open3.capture3(env, *command('--advertise-refs'), binmode: true)
      raise Error, err unless status.success?

      pkt_line("# service=#{SERVICE}\n") + '0000' + out
    end

    # Rack response body for `POST git-upload-pack`. The git process is started when the server begins iterating the
    # body, and the pack is streamed to the client as git produces it.
    def response_body(input)
      StreamingBody.new(env, command, input)
    end

    def command(*args)
      ['git', *config_args, 'upload-pack', '--stateless-rpc', *args, path]
    end

    private

    def path
      @path ||= File.realpath(repository.local_path)
    end

    # Unset GIT_PROTOCOL so the server never speaks protocol v2, even if it was set in the server's own environment.
    def env
      { 'GIT_PROTOCOL' => nil }
    end

    def config_args
      config = [
        # The filestore may be owned by a different user than the web server process.
        ['safe.directory', path],
        # Don't let clients fetch objects that aren't reachable from an advertised ref.
        ['uploadpack.allowTipSHA1InWant', 'false'],
        ['uploadpack.allowReachableSHA1InWant', 'false'],
        ['uploadpack.allowAnySHA1InWant', 'false'],
        # Hide everything, then un-hide the visible refs. Later entries take precedence.
        ['uploadpack.hideRefs', 'refs/'],
        *visible_refs.map { |ref| ['uploadpack.hideRefs', "!#{ref}"] }
      ]

      config.flat_map { |key, value| ['-c', "#{key}=#{value}"] }
    end

    def pkt_line(data)
      format('%04x', data.bytesize + 4) + data
    end

    class StreamingBody
      def initialize(env, command, input)
        @env = env
        @command = command
        @input = input
      end

      def each
        @stdin, @stdout, @stderr, @wait_thr = Open3.popen3(@env, *@command)
        [@stdin, @stdout, @stderr].each(&:binmode)
        # Write the request on a separate thread so a large request can't deadlock against git's output.
        @writer = Thread.new do
          @stdin.write(@input)
        rescue Errno::EPIPE, IOError
          # git exited early, e.g. due to a bad request. The exit status is reported in #close.
        ensure
          @stdin.close unless @stdin.closed?
        end
        @stderr_reader = Thread.new { @stderr.read }

        loop do
          yield @stdout.readpartial(CHUNK_SIZE)
        rescue EOFError
          break
        end
      end

      def close
        return unless @wait_thr

        @stdout.close unless @stdout.closed?
        begin
          Process.kill('TERM', @wait_thr.pid) if @wait_thr.alive?
        rescue Errno::ESRCH
          # Already exited
        end
        @writer.join
        stderr = @stderr_reader.value
        status = @wait_thr.value
        return if status.success? || status.signaled?

        Rails.logger.warn("git upload-pack exited with #{status.exitstatus}: #{stderr}")
      end
    end
  end
end
