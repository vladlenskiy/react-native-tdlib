<h1 align="center">react-native-tdlib</h1>

<p align="center">
  The fastest way to build a real Telegram client in React Native.<br />
  <a href="https://github.com/tdlib/td">TDLib</a> under the hood, prebuilt binaries, one API on iOS and Android. Listed in the official <a href="https://github.com/tdlib/td/blob/master/example/README.md#using-tdlib-in-javascript-projects">TDLib documentation</a> under JavaScript wrappers.
</p>

<p align="center">
  <a href="https://react-native-tdlib.js.org"><strong>Website →</strong></a> ·
  <a href="./docs">Docs</a> ·
  <a href="./example">Example app</a> ·
  <a href="https://www.npmjs.com/package/react-native-tdlib">npm</a>
</p>

<p align="center">
  <a href="https://github.com/vladlenskiy/react-native-tdlib/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/vladlenskiy/react-native-tdlib/ci.yml?branch=master&style=flat-square&label=CI" alt="CI" /></a>
  <a href="https://www.npmjs.com/package/react-native-tdlib"><img src="https://img.shields.io/npm/v/react-native-tdlib.svg?style=flat-square" alt="npm" /></a>
  <a href="https://www.npmjs.com/package/react-native-tdlib"><img src="https://img.shields.io/npm/dm/react-native-tdlib.svg?style=flat-square" alt="downloads" /></a>
  <a href="https://github.com/vladlenskiy/react-native-tdlib/stargazers"><img src="https://img.shields.io/github/stars/vladlenskiy/react-native-tdlib?style=flat-square" alt="stars" /></a>
  <a href="https://github.com/vladlenskiy/react-native-tdlib/network/dependents"><img src="https://img.shields.io/badge/used%20by-dependents-blue?style=flat-square&logo=github" alt="used by" /></a>
  <a href="./LICENSE"><img src="https://img.shields.io/npm/l/react-native-tdlib.svg?style=flat-square" alt="license" /></a>
  <img src="https://img.shields.io/badge/platform-ios%20%7C%20android-lightgrey?style=flat-square" alt="platforms" />
  <a href="https://react-native-tdlib.js.org"><img src="https://img.shields.io/badge/website-react--native--tdlib.js.org-229ED9?style=flat-square" alt="website" /></a>
</p>

<p align="center">
  <a href="./example">
    <img src="./docs/images/example.gif" alt="Example app demo — login, chat list, messaging, reactions, typing" width="900" />
  </a>
</p>

<p align="center">
  <sub>↑ The example app shipped in <a href="./example"><code>example/</code></a>. <code>npm install</code>, run, log in.</sub>
</p>

---

## Why

Building a Telegram client should not start with an hour-long TDLib compile. This library ships **prebuilt** TDLib binaries for iOS (`xcframework`, device + simulator) and Android (`arm64-v8a`, `armeabi-v7a`, `x86_64`), wraps the whole API in a single RN module, and streams every update to JS through `NativeEventEmitter`.

- 🚀 **75 first-class methods** — auth, chats, members, messages, media and albums, message links, forum topics, reactions, files, options, users, plus `invoke` for any other TDLib function.
- 🔄 **Real-time updates** — new messages, typing, read receipts, download progress, reactions.
- 🧩 **Cross-platform parity** — iOS and Android emit the same TDLib JSON shape. Write once.
- 🟦 **Fully typed** — `.d.ts` covers every method, event and result.
- 📦 **Zero native setup** — no `cmake`, no `brew install`. `pod install` and go.
- 🎬 **Ships with a Telegram-like example app** — auth wizard, chat list, message view, reactions, reply, typing.

## Install

```bash
npm install react-native-tdlib
cd ios && pod install
```

Requires React Native ≥ 0.76 with the New Architecture (the default since 0.76), iOS ≥ 15.1, Android `minSdk` ≥ 24. Apps on the old architecture can stay on 2.x; see [Migrating to 3.0](./docs/migrating-to-3.md).

## Hello, Telegram

```ts
import TdLib from 'react-native-tdlib';
import {NativeEventEmitter, NativeModules} from 'react-native';

const emitter = new NativeEventEmitter(NativeModules.TdLibModule);

// 1) Start TDLib
await TdLib.startTdLib({api_id: 12345, api_hash: 'your_hash'});

// 2) Listen for everything
emitter.addListener('tdlib-update', e => {
  if (e.type === 'updateNewMessage') {
    console.log('📨', JSON.parse(e.raw).message);
  }
});

// 3) Log in (drive via updateAuthorizationState — see docs)
await TdLib.login({countrycode: '+1', phoneNumber: '5551234567'});
await TdLib.verifyPhoneNumber('12345');

// 4) Load chats, send a message
await TdLib.loadChats(25);
const chats = JSON.parse(await TdLib.getChats(25));
await TdLib.sendMessage(chats[0].id, 'Hello from React Native!');
```

## Example app

A full Telegram-like reference client ships under [`example/`](./example): login wizard, chat list with live updates, chat view with reactions, reply, typing indicator, photo previews, pagination.

```bash
git clone https://github.com/vladlenskiy/react-native-tdlib.git
cd react-native-tdlib/example && npm install
cd ios && pod install && cd ..
# Provide your TDLib api_id / api_hash from https://my.telegram.org/apps:
cp .env.example .env
$EDITOR .env
npx react-native run-ios       # or run-android
```

## Used by

Apps and projects shipping `react-native-tdlib`:

<!-- Add your project below in the format: `- [Name](url) — one-line description.` -->

_Using `react-native-tdlib` in production?_ Open a PR adding your project here, or list yours via the [GitHub dependents](https://github.com/vladlenskiy/react-native-tdlib/network/dependents) view.

## Documentation

- **[Getting Started →](./docs/getting-started.md)** — install, auth flow, first chat.
- **[API Reference →](./docs/api-reference.md)** — all 75 methods, grouped.
- **[Cookbook →](./docs/cookbook.md)** — practical recipes (messages, media, albums, editing, forwarding, muting, message links, search, members, forum topics, reactions, files, options, typing, an encrypted database).
- **[Events →](./docs/events.md)** — `tdlib-update` stream, update types cheatsheet.
- **[Platform Parity →](./docs/platform-parity.md)** — how iOS and Android stay in sync.
- **[Migrating to 3.0 →](./docs/migrating-to-3.md)** — New Architecture only, what changes for apps on 2.x.

## Contributing

Pull requests welcome. See [CONTRIBUTING.md](./docs/contributing.md) for the local workflow.

Before submitting: `npm test` must pass and the example app must build on both platforms.

## Community & support

- 🐛 **Bugs / feature requests** → [GitHub Issues](https://github.com/vladlenskiy/react-native-tdlib/issues)
- 💬 **Questions / discussion** → [GitHub Discussions](https://github.com/vladlenskiy/react-native-tdlib/discussions)
- 🐦 **Updates** → [@vladlensk1y](https://x.com/vladlensk1y) on Twitter/X
- ✉️ **Private** → vkaveev@outlook.com

## Sponsor this project

Open source takes time. If this library saves you a week of wrestling with `cmake` and TDLib internals, consider supporting development:

<p>
  <a href="https://github.com/sponsors/vladlenskiy"><img src="https://img.shields.io/badge/Sponsor-EA4AAA?style=for-the-badge&logo=github-sponsors&logoColor=white" alt="Sponsor on GitHub" /></a>
</p>

Sponsors are listed in the [`CHANGELOG`](./CHANGELOG.md) and on the repository homepage.

## Star History

<a href="https://www.star-history.com/?repos=vladlenskiy%2Freact-native-tdlib">
 <picture>
   <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/chart?repos=vladlenskiy/react-native-tdlib&type=date&theme=dark&legend=top-left" />
   <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/chart?repos=vladlenskiy/react-native-tdlib&type=date&legend=top-left" />
   <img alt="Star History Chart" src="https://api.star-history.com/chart?repos=vladlenskiy/react-native-tdlib&type=date&legend=top-left" />
 </picture>
</a>

## License

[MIT](./LICENSE) © Vladlen Kaveev and contributors. TDLib itself is licensed under the Boost Software License.
