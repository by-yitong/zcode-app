# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this project is

`zcode_app` is a **Flutter mobile client for ZCode** (智谱AI's AI coding assistant at zcode.z.ai). It is a **thin client** over ZCode's *Relay* remote-control architecture: the app speaks ZCode's private WebSocket protocol to the relay server, which forwards RPC to a **ZCode desktop host process** that runs the actual AI agent and filesystem. The app only sends commands and renders streaming results — it does no AI inference or file I/O itself.

The entire ZCode protocol is **reverse-engineered** (not officially documented). `docs/` holds the protocol spec and `tool/` the probe scripts that produced it. They are more authoritative than assumptions from similar products, but they were written at different times: **`docs/v4-API协议规格.md` is the canonical spec** and carries the newest dated notes (2026-12-02: account login, device list, bootstrap, sessions-index). Where an older doc (`API协议规格.md`, `API逆向分析.md`) disagrees with it, the newer dated note wins.

## Commands

```bash
flutter pub get                      # install/refresh deps
flutter run                          # run on attached device/emulator (Android only — no iOS target configured)
flutter analyze                      # lint + static analysis (flutter_lints)
flutter test                         # run all widget/unit tests
flutter test test/widget_test.dart   # run a single test file
flutter build apk --debug && adb install -r build/app/outputs/flutter-apk/app-debug.apk   # install the debug build on a connected phone
```

Toolchain: Flutter 3.47.9 stable / Dart 3.13 (as of 2026-12-02; `.metadata` and older docs may quote other versions). The flutter/dart binaries live at `~/.local/bin/`.

The debug build installs as a **separate package** (`com.zcode.zcode_app.debug`, launcher label "ZCode 调试") next to the release package (`com.zcode.zcode_app`), so `flutter run` never overwrites a release install. When a phone is connected, the app's own logs are readable with `adb logcat | grep flutter` (tags in brackets such as `[Relay]`, `[Workspace]`, `[SessionsIndex]`) — this is how the current account/ws2 flow was verified. Running any `flutter` command on this machine may rewrite `analysis_options.yaml` (the SDK appends analyzer excludes) and `pubspec.lock`; those are tool side effects, not part of your change.

**No code generation is currently active.** `freezed`, `json_serializable`, and `riverpod_generator` are declared in `pubspec.yaml` but **not used** — models (`lib/data/models/`) and providers (`lib/providers/`) are hand-written plain Dart. If you add `@freezed`/`@riverpod` annotations, run `dart run build_runner watch --delete-conflicting-outputs`.

## Architecture

Four layers (see `docs/开发方案.md §4.1`):

```
UI (features/*/screens)  →  Riverpod providers (providers/)  →  Repositories (data/repositories/)  →  RelayClient (WS) + ZcodeApiClient (HTTP) + SecureStorage
```

- **State management: Riverpod 2.x, hand-written providers** (no codegen). All providers live in `lib/providers/app_providers.dart` (infra/session/relay/repositories) and `lib/providers/chat_provider.dart`. `relayClientProvider` derives a `RelayClient` from the stored `ZcodeSession`; everything downstream (`workspaceRepositoryProvider`, `chatProvider`) becomes available only once a valid session exists.
- **Routing: go_router**, declared as a global `goRouterProvider` in `lib/shared/theme/app_router.dart`. Chat screen is opened via query params `/chat?workspace=<path>&task=<id>`.
- **Entry: `lib/main.dart`** wraps the app in `ProviderScope`; the theme mode is restored from the saved preference at startup (dark unless the user switched).

### The Relay protocol — `lib/core/relay/` (the heart of the app)

This is the most important code to understand. Connection lifecycle in `relay_client.dart`:

0. **Account credentials** (`ZcodeAccountApi`, plain HTTPS): OAuth login (`/api/v1/oauth/token`) yields a **zcode JWT**; `GET /api/v1/remote/device` lists the paired desktops (each row = one registration: `device_sid`, `device_mid`, `online`, `meta`); `POST /api/v1/remote/token` swaps the JWT for a short-lived **terminal token**.
1. **WebSocket connect** to `wss://zcode.z.ai/api/v1/remote/ws2?token=<terminal-token>&mid=<device_mid>`.
2. **Auth**: send `auth_init` (`device_sid`, `meta`, `client_ts`; no `role`) and wait for `auth_ack` with `pair_status == "matched"`. **There is no HMAC challenge and no cookie on this path** — the legacy `sid/hash` URL + `/ws` handshake was removed.
3. **data-layer requests** (JSON, matched by `requestId`): `bootstrap-request` (workspaces + tasks), `workspace-bridge-open`.
4. **Workspace Bridge** opens a channel to the desktop host; server auto-pushes an **RPC Init** frame (type=200). `_rpcReady` must be true before any RPC call.
5. **RPC frames** carry the actual business calls, encoded in a **self-describing binary format**.

Two pairing maps drive async dispatch in `RelayClient`: `_pending` (data-layer `requestId` → completer) and `_pendingRpc` (RPC `id` → completer). RPC event subscriptions (type=204) route to both a per-subscription controller and the global `onSessionEvent` stream.

`rpc_codec.dart` implements the **binary wire format**: tag-byte + varint(LEB128) per value (tag 0=null, 1=string, 2/3=bytes, 4=list, 5=JSON, 6=int). Frame = `[header] + [body]` where header is `[typeCode, id, channel, method/event]`. RPC type codes: 100=PromiseRequest, 102=EventListen, 200=Init, 201=OK, 202/203=Error, 204=EventFire.

Key RPC methods (all reverse-engineered; see `docs/v4-API协议规格.md`): `zcode-agent.helloConversationV4` + `initializeConversationV4` (the V4 handshake every bridge needs once), `zcode-agent.subscribeConversationV4` / `onDynamicConversationFrame` (a conversation's snapshot + delta frames), `zcode-agent.sendConversationCommandV4` (send a message, resolve a permission, switch model…), `zcode-agent.subscribeSessionsIndexV4` (live task list for one workspace), `project.readTree` (the global project/task tree). The older `zcode-task.*` / `zcode-session.*` names in `ChatRepository` and older docs belong to the pre-3.16 protocol.

### How a chat turn flows (`chat_provider.dart`)

The bridge must point at the conversation's workspace (`ensureBridgeOpen`, with `taskId`/`taskHostId` or `project` so the desktop switches to the right window). Then `ChatNotifier` runs the V4 handshake and calls `subscribeConversationV4`; the stream's **first frame is a snapshot** of the conversation and later frames carry **deltas** (`row.appended`, `row.upserted`, …) which `_onV4Frame` folds into the message list. Older history is paged in with `conversationRowsRangeV4`. Sending is `sendConversationCommandV4`. `sessionsIndexSyncProvider` keeps the workspace's task list (`allTasksProvider`) current. The `SessionEvent` / `AgentEvent*` types in `relay_events.dart` describe the pre-3.16 event stream and are no longer the main path.

## Critical constraints & gotchas

- **Login is account-based (3.16+).** Login page (`LoginScreen`) → in-app OAuth (`AccountLoginScreen`, WebView) → the JWT is stored (`ZcodeAccount`) → device picker (`DevicePickerScreen`) → `ZcodeSession` (`deviceSid` + `mid`). A stored session is reused at startup. When the JWT expires, `ZcodeAccountApi` throws `AccountAuthExpiredException` (HTTP 401) — surface a **re-login** action (`AppRoutes.login`), don't treat it as a network error.
- **Devices.** `GET /api/v1/remote/device` returns one row per registration; rows sharing a `device_mid` are the same computer and are merged (`DevicePickerScreen.groupDevices`). Only registrations with `online: true` can be connected to, so offline computers are shown dimmed and are not selectable. The startup path checks the saved device first and goes straight to the device picker when it is known to be offline.
- **The legacy REST "path A" is unvalidated.** `ZcodeApiClient`/`AppConfig.remoteControlApiPrefix` (`/web-remote?remoteControlToken=...`) never worked without a real `remoteControlToken`; the account REST calls in `ZcodeAccountApi` are the ones that are verified.
- **The desktop host must be online** for any bridge/RPC work. `workspace-bridge-error` with `reason: "desktop-disconnected"` means the host process isn't connected to the relay.
- **A bridge needs an open desktop window.** `bootstrap` lists the windows the desktop currently has open. The global project tree (`readTree`) is an RPC call, so it can only be read **after** a bridge exists: when the desktop has only a draft conversation open, the app opens the bridge on that draft workspace (`Workspace.bridgeHostOf`) and reads the tree through it. With no window open at all there is nothing to bridge to.
- **`window-project` is not available on desktop 4.1.2.** `readTree` falls back to the `project` channel and remembers that (`ReadTreeChannel`), otherwise every bridge open wastes a second on a channel timeout.
- **`ZCode Agent runtime is not running` is not an error.** `subscribeSessionsIndexV4` is `existing-only`: a workspace whose runtime has not been started (no conversation opened yet) rejects the subscription. The app resubscribes once a conversation subscription succeeds (`RelayClient.onConversationSubscribed`).
- **One terminal per registration.** The app authenticates with the registration's `device_sid`; another remote connecting with the same registration takes over (the web shows 「另一台远程控制设备已经接入」). Don't open parallel connections with one registration in probes.
- **device_sid conflicts kick each other off.** The probe's WS connection and the desktop host share a device_sid; the app should generate/use an independent device_sid to avoid disconnecting the desktop (see `API协议规格.md §9`).
- **`workspaceKey` == `workspacePath`** in this protocol (verified). `Workspace.fromJson` sets `workspaceKey = workspacePath`. Local workspace entries from `bootstrap` carry no `workspaceIdentity`; it equals the path.

## Reverse-engineering workflow

The protocol in `docs/` was reverse-engineered incrementally; later corrections supersede earlier claims (each doc carries dated probe references). When working on protocol code:

- `tool/probe*.dart` are standalone `dart run` scripts that drive a live session to capture/verify protocol behavior. They target the **legacy** `sid/hash` + `/ws` flow; `tool/probe25.dart` was its end-to-end probe. No probe exists yet for the account/ws2 flow — it has been verified through the running app's logs and the official web client instead. RPC encode/decode helpers in probes are intentionally kept in sync with `rpc_codec.dart`.
- The official web client is the best reference for intended behavior. Its bundle is kept under `work/20261020-213606-zcode-remote-v4-web/evidence/` (3.16.2); the live site (`https://zcode.z.ai/remote/v4/latest/assets/`) can be fetched and searched the same way (sign-in page, device list, file tree and sessions-index behavior were confirmed this way).
- `tool/session.example.json` is the template for probe input; **real `tool/session*.json` and `tool/captures/` are gitignored** (they contain live cookies/tokens — never commit them).
- Capture artifacts (`sample_init_events.json`, `sample_send_events.json`) came from Playwright-driven browser captures and seeded the documented RPC method list.

When you verify or change protocol behavior, add a dated note to the corresponding section of `docs/v4-API协议规格.md` (the canonical spec the app code follows).

## UI / Design conventions

**Read `docs/ui-style-guide.md` before writing any UI.** It defines the app's visual rules — Linear-dark + electric-blue dev-tool tone, signature interactions (mono-for-metadata, foldable tool-call logs, floating Todo panel, douban-style press-to-talk voice), and three hard rules:

1. No inline magic numbers — use `AppSpacing`/`AppRadius`/`AppTextSizes`/`AppTouch` tokens (defined in `lib/shared/theme/app_design_tokens.dart`).
2. Motion only animates `transform`/`opacity`; durations via `AppDur`, curves via `AppEase`. Never bare `Curves.ease`.
3. Status colors via `AppColors` + `*Container` variants, never inline hex.

An interactive HTML preview lives at `design/ui_preview.html` (open in a browser). Shared reusable widgets live under `lib/shared/widgets/` (`AppEmptyState`, `AppTileGroup`, `AppSectionHeader`); use them instead of hand-rolling status views.

Conventions the project owner has asked for directly (2026-12-02) — follow them on new and restyled screens:

- **No bordered cards.** Content sits directly on the page background; grouped tiles (`AppTileGroup`) and list rows use only the faint surface fill, never an outline. Don't reintroduce boxes to separate sections — use spacing and `AppSectionHeader`.
- **Show state in words, not only in color or icons.** Rows carry an explicit label (「在线」/「离线」), and toggles show whether they are on (a highlighted pill or a text toggle such as 「仅看变更」).
- **Follow the official web client's information structure** (what appears, in what order), but keep the app's own container style; the owner's objection is to boxes, not to the web's layout.
- **Chinese copy uses full-width punctuation** (「，」 not ", ").
- **Dimmed rows** use `AppOpacity.disabled`; status colors come from `AppColors` in both themes. The light theme is supported — never hard-code dark-only colors (white with alpha, `AppColors.dark*`) in screens; use `Theme.of(context).colorScheme` or branch on `ThemeData.brightness`.
