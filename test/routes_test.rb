# frozen_string_literal: true

require "test_helper"

# Every route key in testdata/routes.json, called dynamically, must send the method and path it
# binds (each path parameter escaped like encodeURIComponent), and an Idempotency-Key exactly
# where the document declares one.
class RoutesTest < Minitest::Test
  EXPECTED_ROUTES = 107
  TABLE = Support.testdata("routes.json")

  def snake(segment)
    segment.gsub(/(?<=[a-z0-9])(?=[A-Z])/, "_").downcase
  end

  def test_the_table_has_every_route
    assert_equal EXPECTED_ROUTES, TABLE["routes"].size
    assert_equal ["webhooks.verify"], TABLE["handWritten"]
    assert_equal ["webhooks.events.replayMany"], TABLE["excluded"]
    client, = Support.client
    assert_respond_to client.webhooks, :verify
  end

  TABLE["routes"].each do |route|
    define_method("test_#{route['key'].tr('.', '_')}") do
      client, transport, = Support.client
      segments = route["key"].split(".").map { |s| snake(s) }
      name = segments.pop
      node = segments.reduce(client) { |current, segment| current.public_send(segment) }
      method = node.method(name)
      args = []
      kwargs = {}
      method.parameters.each do |kind, param|
        case kind
        when :req then args << (param == :body ? {} : "id 1/é")
        when :opt then args << nil
        when :keyreq then kwargs[param] = {}
        when :key then kwargs[param] = "key-1" if param == :idempotency_key
        end
      end
      method.call(*args, **kwargs)

      assert_equal 1, transport.requests.size
      request = transport.requests.first
      assert_equal route["method"], request[:method]
      path = "https://deployment.example/api/v1#{route['path']}"
      route["pathParams"].each { |param| path = path.sub("{#{param}}", "id%201%2F%C3%A9") }
      assert_equal path, request[:url].split("?").first
      assert_equal route["idempotent"], request[:headers].key?("Idempotency-Key")
      assert request[:headers]["Content-Type"].start_with?("multipart/form-data; boundary=") if route["body"] == "multipart"
      assert_nil request[:body] if route["body"].nil?
      assert_respond_to node, "#{name}_all" unless route["paginate"].nil?
    end
  end
end
