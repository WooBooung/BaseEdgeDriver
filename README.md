# EdgeBridge Base Driver

> A minimal SmartThings Edge driver that talks to **EdgeBridge** / **AndroidEdgeBridge** over LAN.
> Use it as a starter template when you want to wrap an open HTTP API as a SmartThings "Thing".
>
> **What it is, in one line:** an Edge driver template for building **LAN-connected device**
> Things in SmartThings.

[한국어 README →](README.ko.md)

## What this is

This driver exists for one reason: **to give developers an easy starting point for turning any open
HTTP API into a SmartThings device.** SmartThings hubs can't talk to arbitrary internet APIs
directly, so the standard pattern is to put a tiny LAN proxy (EdgeBridge) on your network and have
the driver call out through it. Every driver that does this ends up re-implementing the same
boilerplate — mDNS lookup, cosock-based HTTP, redirect registration, an onboarding card. This repo
strips all of that down to ~11 source files you can read top-to-bottom.

Fork it, swap the demo `ping`/`forward` calls for whatever your service actually does, and you
have a working LAN-proxied Thing.

It also demonstrates two patterns that aren't obvious from the SmartThings docs:

1. A clean **setup → main profile switch**, triggered by a single preference toggle.
2. A **stable, user-visible URL** that survives hub restarts (using the bridge's redirect API).

## Demo video

[![EdgeBridge Base demo](https://img.youtube.com/vi/p-HuHYnDc-c/0.jpg)](https://www.youtube.com/watch?v=p-HuHYnDc-c)

▶ <https://www.youtube.com/watch?v=p-HuHYnDc-c>

## How this sample behaves (end-to-end flow)

The driver runs in **two profile phases**. A single button on the demo page moves a device from
phase 1 to phase 2.

### Phase 1 — Setup profile (onboarding)

When you add the device in the SmartThings app, it lands here.

1. Driver scans the LAN for `_edgebridge._tcp` (mDNS). On hit → caches `bridge_ip:bridge_port` and
   registers a stable redirect `http://<bridge>:<port>/sample` that proxies to the hub's
   in-driver HTTP server (whose port is dynamic — the redirect makes it stable).
2. The setup card shows:
   - The discovered bridge address (or "not found" + a manual IP/port preference)
   - A clickable link to the stable redirect URL
3. Tap the link → browser opens the demo page, served by the driver's in-hub HTTP server. See
   ["What's on the demo page"](#whats-on-the-demo-page) below.
4. Type any sample token (optional) → click **Complete Setup**. The driver persists the token
   and swaps the profile to `main`. The setup card disappears.

### Phase 2 — Main profile (running)

Same device, different profile. Now you have:

- **Momentary push button** — tap to fire a `ping` to the bridge.
- **Switch** (read-only status indicator):
  - **on** = last ping succeeded (bridge alive)
  - **off** = last ping failed (timeout / refused / non-200 / bad JSON / missing `bridgeVersion`)
- **healthCheck** mirrors the same online/offline status.
- **Add New Device** preference — flip ON to spawn another fresh setup-profile device on the same
  hub (one bridge can host many drivers). Edge-detection guard prevents accidental respawns when
  the driver restarts or unrelated preferences change.

### Why this shape?

- Most LAN-bridge drivers need: discovery → some auth/config (token) → run.
- The two-profile pattern keeps onboarding UX out of the running driver — no wasted capabilities,
  no setup card cluttering normal operation.
- The momentary-button + read-only-switch pattern is a clean way to expose "trigger an action,
  see the result" without misusing a writable switch.

Replace the `ping` call inside the momentary handler with your own API call and you've got a
working LAN-controlled device.

## "Bridge alive" — what counts

The `ping()` wrapper in `src/bridge_api.lua` returns success only if **all** of these hold:

1. TCP connect succeeds within ~10 seconds
2. HTTP status is 200
3. Response body parses as JSON
4. Response JSON contains a `bridgeVersion` field

Any other outcome (timeout, refused, 5xx, malformed body) returns `nil + reason`, the switch
flips to `off`, and `healthCheck` reports `offline`.

## What's on the demo page

A single self-contained HTML page (vanilla JS, inline CSS, no external dependencies), served by
the driver's in-hub HTTP server and reached through the bridge's stable redirect.

| Section | What it does |
|---|---|
| **Header** | Shows the auto-discovered `bridge_ip:bridge_port`. |
| **EN / KO language tabs** | Reusable i18n pattern using vanilla JS show/hide — no library, no build step. Copy this snippet into your own driver verbatim. |
| **Token input + Complete Setup** | One field, one button. Type any sample token (optional, UTF-8 / Korean / emoji all OK) and click the button — the driver persists the token and swaps the device from the `setup` profile to `main` in a single round-trip. The stored value is masked on display (`****<last 4>`). |
| **DEMO ONLY notice** | Reminds the developer not to paste production credentials — anyone on the LAN with the bridge URL can read what's on this page. |

The page intentionally stays minimal: one input + one button. For more complex bridge interactions
(ping / forward / callback), see the wrapper functions in `src/bridge_api.lua` — they are kept as
reference code you can copy into your own driver.

## Credits

- **EdgeBridge** by **Todd Austin** — <https://github.com/toddaustin07/edgebridge>
  The upstream LAN proxy this driver targets. All credit for the bridge concept and the HTTP API
  surface goes to him.
- **AndroidEdgeBridge** — Android reimplementation by [Booung](https://github.com/Booung) that
  adds:
  - mDNS auto-advertisement (`_edgebridge._tcp`)
  - Persistent callback storage with named keys
  - Play Store: *coming soon — link will be added on release*

If you only need the original feature set, point this driver at Todd's EdgeBridge. If you want
auto-discovery and callback features, point it at AndroidEdgeBridge.

## Try it without cloning (use the prebuilt driver)

If you just want to *see* the driver in action — no build, no clone — enroll your hub in the
shared test channel below and install the **EdgeBridge Base** driver:

**Channel invitation:** <https://bestow-regional.api.smartthings.com/invite/kVln61v16l49>

1. Open the invitation link on the same browser/account that owns your SmartThings hub.
2. Accept the invitation and select the hub you want to enroll.
3. In SmartThings → channel page → install the driver named **EdgeBridge Base**.
4. SmartThings app → Add device → *Scan nearby* → the driver creates an "Edge Bridge Base"
   device. Tap it → setup card appears.

> ⚠ **Network requirement:** the demo HTML page is served by the driver's in-hub HTTP server
> and is only reachable from devices on the **same LAN as the SmartThings hub**. Open the link
> from a phone/laptop on the same Wi-Fi as the hub. Cellular / VPN / different subnet won't
> reach it.

You'll also need either Todd Austin's **EdgeBridge** or **AndroidEdgeBridge** running somewhere
on that same LAN so the driver has a bridge to talk to. See [Credits](#credits).

## Quick start (build it yourself)

```bash
git clone https://github.com/WooBooung/EdgeBridgeBaseDriver
cd EdgeBridgeBaseDriver
smartthings edge:drivers:package . --channel <your-test-channel> --hub <your-hub>
```

Then in the SmartThings app: Add device → "Scan nearby" picks up the new driver → tap the new
device → setup card appears with the bridge link.

Open the demo page from the link, then click **Complete Setup**. The device switches to the main
profile (momentary + switch capabilities appear).

## EdgeBridge API used

| Endpoint | Purpose | Todd's EdgeBridge | AndroidEdgeBridge |
|---|---|:---:|:---:|
| `POST /api/ping` | Health check | ✅ | ✅ |
| `GET /api/forward?url=<target>` | Proxy a request to `<target>` | ✅ | ✅ |
| `POST /api/redirect?path=<p>&target=<url>` | Make `<bridge>:<port><p>` proxy to `<url>` | ✅ | ✅ |
| `POST /api/callback?name=<key>` | Store a value under `<key>` | ❌ | ✅ |
| `GET /api/callback/<key>` | Read it back | ❌ | ✅ |

The **callback** endpoints are an **AndroidEdgeBridge-only** addition. The wrappers in
`src/bridge_api.lua` (`register_callback` / `read_callback`) return `not_supported` against the
original EdgeBridge so callers can detect and skip them at runtime.

## Project layout

```
EdgeBridgeBaseDriver/
├── config.yml                                  # packageKey: edgebridge-base
├── fingerprints.yml                            # empty (discovery-based)
├── profiles/
│   ├── setup.yaml                              # phase 1 — onboarding (setupCard)
│   └── main.yaml                               # phase 2 — momentary + switch + addNewDevice pref
├── capabilities/
│   └── samplecircle50208.setupCard.json        # public custom capability (reused)
└── src/
    ├── init.lua                                # lifecycle, glue, capability handlers
    ├── discovery.lua                           # initial device + add_setup_device
    ├── mdns.lua                                # _edgebridge._tcp lookup
    ├── http_client.lua                         # cosock-based mini HTTP/1.0
    ├── bridge_api.lua                          # ping / forward / redirect / callback wrappers (reference)
    ├── profile_switcher.lua                    # one-shot setup -> main swap
    ├── setup_server.lua                        # in-hub HTTP server (serves the demo page)
    ├── setup_html.lua                          # the demo page (EN/KO + token input + Complete Setup)
    └── emitters.lua                            # setupCard HTML emitter
```

Both profile YAMLs include an inline `deviceConfig:` block so `smartthings edge:drivers:package`
is the only command needed to deploy — no extra registration step.

## Where to start reading

1. **`src/bridge_api.lua`** — the EdgeBridge HTTP wrappers. Copy these into your own driver.
2. **`src/mdns.lua`** — `_edgebridge._tcp` discovery via `st.mdns`.
3. **`src/profile_switcher.lua`** — the edge-guard pattern for swapping profiles cleanly mid-life.
4. **`src/setup_html.lua`** — the EN/KO i18n pattern + interactive demo page.

## License

Apache License 2.0 — see [LICENSE](LICENSE).
