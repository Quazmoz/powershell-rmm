# PowerShell RMM

A source-only, local-first remote monitoring and management (RMM) prototype with a Flutter dashboard, Go hub and Go agent. The original concept uses connected agents to display machine OS details, disk usage and connection state. 

**Status: experimental, read-only development preview. Not intended for production or internet exposure.** The hub binds only to a literal loopback address, the agent and dashboard require separate local credentials, and mutating remote actions are disabled. No shared cloud service, account, or project credentials are required.

## Components

- `flutter_frontend/`: Flutter dashboard (desktop development target), local operator login, agent discovery, disk capacity and OS status.
- `go_backend/server/`: HTTP/WebSocket hub for local agents.
- `go_backend/agent/`: Go machine monitoring agent.
- `flutter_frontend/assets/scripts/Manage-Server.ps1`: legacy standalone Windows administration reference. Not invoked by the Flutter/Go prototype; contains functions that can modify target systems. Review and use separately only on machines you administer.

## Local setup

Install Go 1.24.4 or a compatible supported Go toolchain and Flutter with Dart 3.8 or newer. Start the hub, agent, and dashboard on the same development machine. The default port is 8080.

Generate two distinct unpredictable local tokens (32+ ASCII characters) using a password manager or your OS cryptographic random generator. Set `RMM_OPERATOR_TOKEN` and `RMM_AGENT_TOKEN` in the hub process environment. Set only `RMM_AGENT_TOKEN` in the agent process environment. Do not commit, log, or reuse the tokens. The hub refuses to start with missing or identical tokens.

From `go_backend/`:

```sh
go run ./server
```

In a second terminal with the agent token set:

```sh
go run ./agent
```

From `flutter_frontend/`:

```sh
flutter pub get
flutter run -d linux # or macos / windows
```

Enter `http://127.0.0.1:8080` and your operator token in the dashboard. The token lives only in the app session. Optional development settings: `RMM_LISTEN_ADDR` (literal loopback IP and port) and `RMM_AGENT_URL` (a literal loopback WebSocket URL ending in `/ws`). Set the dashboard address to the corresponding loopback URL.

Only desktop local development is documented. Android/iOS/web scaffolding is retained from the prototype, but these platforms have not been qualified and must not bypass loopback restrictions.

## Verification

```sh
cd go_backend
go test -race ./...
go vet ./...
cd ../flutter_frontend
flutter pub get
flutter analyze
flutter test
```

The local Go tests cover token separation, unauthorized access, loopback enforcement, forbidden write actions, browser-origin rejection, duplicate agent IDs and an authenticated read-only HTTP/WebSocket round trip. Flutter qualification depends on a local SDK and desktop toolchain. 

## Security boundary

This is deliberately a development-only transport. Plain HTTP/WebSocket is limited to loopback, not suitable for remote or multi-user deployment. The prototype is not a production authorization system; before remote deployment, design and independently verify authenticated encrypted transport, per-agent identities, explicit operator permissions, audit controls, rate limits, and safe lifecycle handling. See [SECURITY.md](SECURITY.md). No cloud credentials or prebuilt agent executable are included.

Licensed under Apache 2.0; see [LICENSE](LICENSE).

Flutter-generated platform scaffolding retains its upstream license; see [NOTICE](NOTICE) and [Flutter license](third_party/FLUTTER-LICENSE.txt).

The old Flutter and CocoaPods dependency locks were deliberately excluded because the cloud-auth dependencies were removed. Generate fresh lockfiles with the Flutter SDK before qualifying a distributable build.
