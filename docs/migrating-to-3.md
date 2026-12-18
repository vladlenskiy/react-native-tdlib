# Migrating to 3.0

From 3.0.0 `react-native-tdlib` is a TurboModule. It is built from a typed codegen spec ([`src/NativeTdLib.ts`](../src/NativeTdLib.ts)) and loads only in apps that run the New Architecture.

## Requirements

| | 2.x | 3.x |
|---|---|---|
| React Native | ≥ 0.60 | ≥ 0.76 |
| Architecture | old or New (through the interop layer) | New only |
| iOS | ≥ 12 | ≥ 15.1 |
| Android `minSdk` | ≥ 21 | ≥ 24 |

The New Architecture is on by default since React Native 0.76, and from 0.82 it cannot be turned off. If your app sets `newArchEnabled=false` in `android/gradle.properties` or installs pods with `RCT_NEW_ARCH_ENABLED=0`, either turn the New Architecture on or stay on `react-native-tdlib@2`.

## What changes for your code

The JavaScript API is the same: every method keeps its name, arguments and result. After upgrading, reinstall pods and rebuild the app:

```bash
npm install react-native-tdlib@3
cd ios && pod install && cd ..
```

If the module is missing at runtime, `import TdLib from 'react-native-tdlib'` throws `TdLibModule not found. react-native-tdlib 3 needs the New Architecture…`. This usually means the app runs on the old architecture or was not rebuilt after the upgrade.

## Staying on 2.x

Pin the major version:

```bash
npm install react-native-tdlib@^2
```

2.x keeps working through React Native's interop layer on the New Architecture as well, and it ships the same TDLib version as 3.0.0 (1.8.71).
