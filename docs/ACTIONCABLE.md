# ActionCable Reference

Thecore uses ActionCable for real-time WebSocket communication, on Solid Cable in the app's own database. Record-change messages flow through `ActivityLogChannel` and are distinguished by a mandatory `topic` key; push notifications have `PushNotificationChannel`; an ATOM with its own console messages has its own channel (`TcpDebugChannel`, …). The frontend contract (connecting, every channel and message) is thecore_backend_commons' `docs/frontend/action-cable.md`.

## Connecting

Connect to `/cable` with the user's JWT in the query (`/cable?token=<jwt>`), or a machine token (thecore-example-overrides): the WebSocket accepts the same machine tokens as REST, stored as `access_token_digest` or legacy `encrypted_access_token` (thecore_backend_commons 3.19.0). A JWT must carry `exp`. A locked user is refused, and their open connections are closed when they are locked.

**Allowed origins** (thecore_backend_commons 3.20.0/3.21.0): automatic. The backend accepts its own origin, every frontend on a sibling subdomain of the backend (same scheme), the frontend(s) at `FRONTEND_URL`, the local dev servers (`http://localhost:5173`, `:3000`, `:8080`, also on `127.0.0.1`), clients sending no `Origin` and `file://`; `ACTION_CABLE_ALLOWED_ORIGINS` (comma-separated) only adds frontends on another domain. See [DEPLOYMENT.md, Frontend origins](DEPLOYMENT.md#frontend-origins-cors-and-websockets).

> **See also:** [GUIDE.md §4.6](GUIDE.md#46-add-a-root-action) for how root actions use ActionCable to push live updates to dashboard views.

---

## Message conventions

Every message sent through a Thecore ActionCable channel **must** include a `topic` key:

```json
{ "topic": "record" }
```

The optional `namespace` key enables a PING–PONG keep-alive convention when set to `"subscriptions"`. In that case, `topic` defaults to `"general"` if omitted.

---

## Built-in topics

### `general`

Default topic when `namespace: "subscriptions"` is present and no explicit topic is set. Used for keep-alive / subscription confirmation messages.

### `record`

Off by default: an installation turns it on with the Setting `action_cable.broadcast_record_changes` = `true` (otherwise subscribing to `ActivityLogChannel` is rejected). Broadcast after a record is created, updated or destroyed, or a save is refused by validation (a bare `valid?` announces nothing), for every model except users, roles and the models that set `self.broadcast_record_changes = false` (a class attribute, inherited by subclasses; thecore_backend_commons 3.19.0). The message never carries the record or any attribute: read the data through the REST API. Keys:

| Key | Type | Values |
|---|---|---|
| `action` | String | `create`, `update`, `destroy` |
| `class` | String | ActiveRecord model class name |
| `success` | Boolean | Whether the action succeeded |
| `valid` | Boolean | Whether validations passed |
| `errors` | Array | Validation error messages |
| `id` | Integer or null | The record's id (`null` for a refused new record) |

### `tcp_debug`

Available when the [Thecore TCP Debug](https://github.com/gabrieletassoni/thecore_tcp_debug) ATOM is included. Since thecore_tcp_debug 3.2.0 these messages no longer go through `ActivityLogChannel`: they have their own channel, `TcpDebugChannel` (room `"tcp_debug"`), which accepts **admins only** and works whatever `action_cable.broadcast_record_changes` holds. Subscribe with `consumer.subscriptions.create("TcpDebugChannel", { received(data) { ... } })`. An ATOM with its own console messages gets its own channel the same way, never the shared record-change room. Additional required keys:

| Key | Values | Meaning |
|---|---|---|
| `status` | `200` | Host responded to ping or TCP connection |
| `status` | `400` | Invalid test type requested |
| `status` | `503` | Host did not respond |
| `message` | Object | `{ "debug_status": String }`: the human-readable result, the same body as the console's HTTP answer |

Since thecore_tcp_debug 3.3.0 the host and port in the message are stripped of surrounding spaces, and the server writes one `[tcp_debug]` info log line per answer (user id, test, host, port, HTTP status); the channel and the payload shape are unchanged.

### `PushNotificationChannel`

Subscribe with `{ channel: "PushNotificationChannel", user_id: <own id> }` (every active push subscription of the user) or `{ subscriber_id: <own subscriber id> }`; anything else streams nothing. Since thecore_backend_commons 3.19.0 every Web Push attempt (delivered or not) is also sent on the subscriber's stream with the Web Push payload `{ id, title, body, sent_at, type, url, icon }`, so the app can show it even where Web Push is blocked.

---

## Subscribing from a Ruby script

Add the dependency:

```ruby
# Gemfile or *.gemspec
gem 'action_cable_client'
```

```ruby
# lib/my_atom.rb
require 'action_cable_client'
```

### Example — receive messages in a Ruby script or model

The JWT token is assumed to have been obtained in a previous step. `timeout`, `websocket_url`, and `channel_name` are variables set in surrounding code.

```ruby
EventMachine.run do
  timer = EventMachine::Timer.new(timeout) { EventMachine.stop }

  client = ActionCableClient.new(websocket_url, channel_name, true, {
    'Authorization' => "Bearer #{token}"
  })

  client.connected do
    client.perform('receive', {
      message: 'Client connected',
      topic: 'home',
      namespace: 'subscriptions'
    })
  end

  client.received do |message|
    # Filter by topic
    if message.dig('message', 'topic') == 'rfid_raw_tag_reading'
      @messages << message.dig('message', 'message', 'uuid')
    end
    EventMachine.stop if @messages.count >= expected_unique_tags
  end
end
```

---

## Subscribing from JavaScript

In a page of the admin UI, `App.cable` is already connected (thecore_ui_rails_admin). In a frontend of its own, create the consumer with `@rails/actioncable` ([REACT_FRONTEND.md](REACT_FRONTEND.md#actioncable)).

```javascript
App.cable.subscriptions.create('ActivityLogChannel', {
  received(data) {
    if (data.topic === 'record' && data.class === 'Vehicle') {
      // Only which record changed: read its data through the REST API
      console.log(data.action, data.id);
    }
  }
});
```

The generated root, member and collection actions subscribe in their `.js` file: edit the `received` callback to add your logic.
