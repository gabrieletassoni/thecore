# frozen_string_literal: true

require "socket"

# A one-thread HTTP server on a free local port for the fakes of the services the line's commands
# call. The including class answers #route(method, path, query, headers, body) with
# [status, body, response headers (optional)]; every request is kept in #requests.
class FakeHttpServer
  attr_reader :requests

  def initialize
    @server = TCPServer.new("127.0.0.1", 0)
    @requests = []
    @thread = Thread.new { loop { serve(@server.accept) } }
  end

  def origin = "http://127.0.0.1:#{@server.addr[1]}"

  def stop
    @thread.kill
    @server.close
  end

  private

  def serve(client)
    method, target = client.gets.to_s.scrub.split
    return unless target&.start_with?("/") # Not HTTP: a TLS handshake.

    headers = {}
    while (line = client.gets) && line != "\r\n"
      key, value = line.split(": ", 2)
      headers[key.downcase] = value.strip
    end
    body = headers["content-length"] ? client.read(headers["content-length"].to_i) : ""
    @requests << { method: method, path: target, headers: headers, body: body }
    path, query = target.split("?", 2)
    status, payload, extra = route(method, path, query.to_s, headers, body)
    extra = { "Content-Length" => payload.bytesize, "Connection" => "close" }.merge(extra || {})
    client.write("HTTP/1.1 #{status} X\r\n#{extra.map { |k, v| "#{k}: #{v}\r\n" }.join}\r\n#{payload unless method == 'HEAD'}")
  ensure
    client.close
  end
end
