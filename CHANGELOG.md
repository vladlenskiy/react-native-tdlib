# Changelog

## [3.2.0](https://github.com/vladlenskiy/react-native-tdlib/compare/v3.1.0...v3.2.0) (2026-12-30)

### Features

* add sendMessageAlbum, getChatAdministrators, getSupergroupMembers, getMessageLink, getMessageLinkInfo and muteChat ([c98b384](https://github.com/vladlenskiy/react-native-tdlib/commit/c98b3847f8c460b53155857ccca61fed7aade990))
* **android:** add albums, chat members, message links, muteChat and startTdLib options ([bed5e91](https://github.com/vladlenskiy/react-native-tdlib/commit/bed5e91bc232aee97d9a7ea583eea283c202a08d))
* **ios:** add albums, chat members, message links, muteChat and startTdLib options ([14b03e5](https://github.com/vladlenskiy/react-native-tdlib/commit/14b03e510062627a15f56371b59bc3b366b5b3f2))

## [3.1.0](https://github.com/vladlenskiy/react-native-tdlib/compare/v3.0.0...v3.1.0) (2026-12-29)

### Features

* add 14 typed methods for media, editing, forwarding, pinning, chat actions, search and forum topics ([116f184](https://github.com/vladlenskiy/react-native-tdlib/commit/116f1845876b35bfbc223991006293391bf75f37))
* add invoke(request) and a filter argument to getChatMessagePosition ([461c0d9](https://github.com/vladlenskiy/react-native-tdlib/commit/461c0d9b149a90bf436ef9cffb21948f9adbedf2))
* **android:** add invoke and harden the TDLib JSON converter ([0885c29](https://github.com/vladlenskiy/react-native-tdlib/commit/0885c29b3c9fdfd37fcd7a9f2afc6c5679a4e123))
* **android:** add media sending, edit, forward, pin, chat actions, search and forum topics ([03daf03](https://github.com/vladlenskiy/react-native-tdlib/commit/03daf03e251bd312b5fccf527951e49568d03267))
* **ios:** add invoke and a filter for getChatMessagePosition ([7d2771b](https://github.com/vladlenskiy/react-native-tdlib/commit/7d2771ba444c2bbc5e0b469a339355c121a1447f))
* **ios:** add media sending, edit, forward, pin, chat actions, search and forum topics ([27091fe](https://github.com/vladlenskiy/react-native-tdlib/commit/27091fed8c94750d1746ad154a97e27187ffca1c))

### Bug Fixes

* **android:** let td_json_client_receive drain a closed client ([a7cb135](https://github.com/vladlenskiy/react-native-tdlib/commit/a7cb135b8f35607180bf66653659000c09d267b8))
* **android:** reject TDLib errors and fix wrong requests ([ca438b6](https://github.com/vladlenskiy/react-native-tdlib/commit/ca438b696f2f3e1087c29dba865b9e78bc69e91f))
* **android:** ship consumer ProGuard rules for TDLib ([13a5538](https://github.com/vladlenskiy/react-native-tdlib/commit/13a553882edc83a977003f8eed62bb2faeb4fe21))
* **ios:** guard arguments, retry startTdLib and keep closing updates ([47ec705](https://github.com/vladlenskiy/react-native-tdlib/commit/47ec7056d8c9b9d3b01f63934c07cf7a6f4418a0))

## [3.0.0](https://github.com/vladlenskiy/react-native-tdlib/compare/v2.5.0...v3.0.0) (2026-12-18)

### ⚠ BREAKING CHANGES

* the library now needs React Native 0.76+ with the New
  Architecture turned on. Apps on the old architecture can stay on 2.x.

  Refs RNTD-15, RNTD-16, RNTD-17

### Features

* add addChannelComment and getChannelCommentPosition ([8b478b1](https://github.com/vladlenskiy/react-native-tdlib/commit/8b478b11a9edb48953603620b6a250b57d49cee5))
* make TdLibModule a TurboModule (New Architecture only) ([89994d9](https://github.com/vladlenskiy/react-native-tdlib/commit/89994d99e5fa2a85123c9d8f8a68dfbb95f5b564))

### Bug Fixes

* drop getChannelCommentPosition ([9b60544](https://github.com/vladlenskiy/react-native-tdlib/commit/9b60544efe064e8690da2494306767d7b7ab3fe4))
* **example:** keep the server id of a sent channel comment ([af5a99e](https://github.com/vladlenskiy/react-native-tdlib/commit/af5a99ec8e81a0045b4ab27ee8d6f9c4f21fb71b))

## [2.5.0](https://github.com/vladlenskiy/react-native-tdlib/compare/v2.4.0...v2.5.0) (2026-12-15)

### Features

* update TDLib to 1.8.71 on iOS and Android ([2e8ca0e](https://github.com/vladlenskiy/react-native-tdlib/commit/2e8ca0e3e06ed51decf1a757bb2217a93bac2fe0))

### Bug Fixes

* **android:** take SDK levels from the app's root project ([a457bf4](https://github.com/vladlenskiy/react-native-tdlib/commit/a457bf4063a6944e07122d39865d9997148137e2))
* **build:** address review findings in the TDLib build scripts ([161a1bf](https://github.com/vladlenskiy/react-native-tdlib/commit/161a1bf4f0b1e1f61e28b1119aab3d499e0d92b7))
* close the TDLib client when the JS runtime reloads ([7677ed7](https://github.com/vladlenskiy/react-native-tdlib/commit/7677ed74660f9b9af0ad227c026d41419cf26437))
* **example:** also hold back major updates in example/ until the next RN template ([835fa83](https://github.com/vladlenskiy/react-native-tdlib/commit/835fa83864b946d7cadb37084a82bbc66b0301ff)), references [#187](https://github.com/vladlenskiy/react-native-tdlib/issues/187)
* **example:** keep RN upgrades out of Dependabot and harden Metro and Jest setup ([753beea](https://github.com/vladlenskiy/react-native-tdlib/commit/753beea7537ef64141a977efde34c7b005cd1d18))
* **example:** require patched activesupport and concurrent-ruby in the Gemfile ([bd1c535](https://github.com/vladlenskiy/react-native-tdlib/commit/bd1c5352e84fa0f482e8906a252945117dc3372c))
* **example:** require Ruby 3.1 to match the activesupport 7.2 floor ([d88649b](https://github.com/vladlenskiy/react-native-tdlib/commit/d88649b27c2ec8db81850725c9eaaebeba3a51a1))
* **ios:** send forum topic and thread ids under the schema field names ([c75ee49](https://github.com/vladlenskiy/react-native-tdlib/commit/c75ee49023f80f907a74f69312165120bd62e949))
* **ios:** tear the client down when a low-level receive gets Closed ([d370e57](https://github.com/vladlenskiy/react-native-tdlib/commit/d370e5777122e8ac408b62bc09e2c9ea092ee366))
* serialize client teardown with invalidation ([a4c5bea](https://github.com/vladlenskiy/react-native-tdlib/commit/a4c5bea223391406d457994418cec4626f7002c4))
* track every closing TDLib client across reloads ([9366678](https://github.com/vladlenskiy/react-native-tdlib/commit/93666783b77d5539a7b4f058c39f4c16989dbfec))

## [2.4.0](https://github.com/vladlenskiy/react-native-tdlib/compare/v2.3.0...v2.4.0) (2026-11-25)

### Features

* add a use_test_dc option to startTdLib ([e7ca970](https://github.com/vladlenskiy/react-native-tdlib/commit/e7ca970a943e777d29ab9b40467e2ec7687c8f12))

### Bug Fixes

* **android:** drop the application element from the library manifest ([9e50b46](https://github.com/vladlenskiy/react-native-tdlib/commit/9e50b46e4a1211d09fb8dbfc5e2dce7128aaf0f6))
* **android:** let autolinking find the native module ([9dc3690](https://github.com/vladlenskiy/react-native-tdlib/commit/9dc3690787d066fdaecaefaef269d4ec6813b4ab))
* pass supergroup ids to TDLib as 64-bit integers ([e3994e9](https://github.com/vladlenskiy/react-native-tdlib/commit/e3994e96223ca1e7c366f0c593e08a62ceb16623))

## [2.3.0](https://github.com/vladlenskiy/react-native-tdlib/compare/v2.2.1...v2.3.0) (2026-05-07)

### Features

* add deleteMessages API ([#82](https://github.com/vladlenskiy/react-native-tdlib/issues/82)) ([e213758](https://github.com/vladlenskiy/react-native-tdlib/commit/e2137586bcf725a413e62dc11a056d95b9e1ee5b))
* add getTextEntities API ([#83](https://github.com/vladlenskiy/react-native-tdlib/issues/83)) ([108ee80](https://github.com/vladlenskiy/react-native-tdlib/commit/108ee80197cc5053407586fe238d3656a88fb572))
* **site:** landing page with GitHub Pages deploy ([c9cb2d3](https://github.com/vladlenskiy/react-native-tdlib/commit/c9cb2d31f4afa4de2e22fc1474508370d4c39eae))
* **site:** move to react-native-tdlib.js.org custom domain ([57bce95](https://github.com/vladlenskiy/react-native-tdlib/commit/57bce95de9a0fac2a3718c1830a728bc8a91f7a3))
* **site:** SEO essentials — sitemap, robots, JSON-LD, icons, theme-color ([e4cd6d1](https://github.com/vladlenskiy/react-native-tdlib/commit/e4cd6d1ca3e67530eb7ea718be3ca275da5d58a4))

### Bug Fixes

* **site:** drop non-standard Host directive from robots.txt ([84b2f04](https://github.com/vladlenskiy/react-native-tdlib/commit/84b2f04b1c4d248526a339dce7b6ce167121cd41))
* **site:** drop undefined chatId from quick-start BOOT snippet ([9b19a8d](https://github.com/vladlenskiy/react-native-tdlib/commit/9b19a8d9b72970e021662b042c1dc66a46e063f9))
* **site:** keep code blocks from triggering horizontal page scroll on mobile ([74dbda1](https://github.com/vladlenskiy/react-native-tdlib/commit/74dbda12bae92e6f011b0c55dc9819060780fbfa))
* **site:** pull OG version from CHANGELOG instead of hardcoded string ([586f095](https://github.com/vladlenskiy/react-native-tdlib/commit/586f0953399aaba3d64d6049d7925c82268fc946))

## [2.2.1](https://github.com/vladlenskiy/react-native-tdlib/compare/v2.2.0...v2.2.1) (2026-04-21)

## [2.2.0](https://github.com/vladlenskiy/react-native-tdlib/compare/v2.1.0...v2.2.0) (2026-04-20)

### Features

* enhance chat experience with typing indicator and UI improvements ([ec1ec2c](https://github.com/vladlenskiy/react-native-tdlib/commit/ec1ec2cc26a93c2412cf6697b47c879c5d5a6da3))

## [2.1.0](https://github.com/vladlenskiy/react-native-tdlib/compare/v2.0.2...v2.1.0) (2026-04-18)

## [2.0.2](https://github.com/vladlenskiy/react-native-tdlib/compare/v2.0.1...v2.0.2) (2026-04-18)

## [2.0.1](https://github.com/vladlenskiy/react-native-tdlib/compare/v2.0.0...v2.0.1) (2026-04-17)

## [2.0.0](https://github.com/vladlenskiy/react-native-tdlib/compare/v1.3.4...v2.0.0) (2026-04-17)

## [1.3.4](https://github.com/vladlenskiy/react-native-tdlib/compare/v1.3.3...v1.3.4) (2026-04-17)

## 1.3.3 (2026-04-17)
