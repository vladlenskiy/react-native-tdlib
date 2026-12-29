# Platform Parity

This bridge aims for **identical JS-visible behaviour** on iOS and Android. If you find a behavioural divergence, it's a bug — please open an issue.

## What "parity" means here

- **One event name**: both platforms emit updates on `tdlib-update`. No `TDLibUpdate` vs `tdlib-update`, no legacy aliases.
- **Identical payload shape**: `{type: string, raw: string}`. `type` is the camelCase TDLib name (`updateNewMessage`, `updateFile`, …); `raw` is TDLib JSON — `@type` markers, snake_case keys everywhere. Android still writes `int64` and `bytes` fields differently, see [Known divergences](#known-divergences).
- **Same error codes and messages** for rejected promises. A TDLib error rejects with TDLib's numeric code as a string (`"400"`, `"404"`, …) and its message; local failures use `CLIENT_NOT_INITIALIZED`, `INVALID_INPUT` and `MODULE_INVALIDATED`. See [Errors](./api-reference.md#errors).
- **Same method signatures** across the native modules — when a JS call crosses the bridge, the order and types of arguments match.
- **`invoke` for any TDLib function** — resolves with TDLib's result as a JSON string and rejects TDLib errors like every other method. The library owns `@extra` on both platforms: a caller's `@extra` is ignored and the result has none.
- **Fire-and-forget semantics** for `td_json_client_send` — it resolves immediately with `"Request sent successfully"` on both platforms. With `startTdLib` running, TDLib's answer to the request is dropped and only updates arrive on `tdlib-update`. In low-level mode (`td_json_client_create` without `startTdLib`) answers and updates come from `td_json_client_receive`.
- **Same option format**: `getOption` returns booleans as `"true"`/`"false"` and integers as decimal strings.
- **Same TDLib log verbosity**: 0 (fatal errors only) by default.

## How it's implemented

### iOS

The iOS module uses TDLib's **native C JSON interface** directly (`td_json_client_send` / `td_json_client_receive`). The receive loop runs on a background queue, reads raw JSON strings from TDLib, and emits them as `tdlib-update` events unchanged. That means `raw` is already canonical TDLib JSON — no conversion needed.

For request correlation (matching a JS promise to its response), every request sent by a high-level method, `invoke` included, gets an auto-generated `@extra` field that replaces any `@extra` the caller set; the receive loop looks it up in a pending-promise table and removes it from the result. A response whose `@type` is `error` rejects the promise. `td_json_client_send` requests are not in that table, so their responses are dropped.

### Android

The Android module uses TDLib's **typed Java bindings** (`TdApi.Object` tree). Those Java objects would, by default, serialize to camelCase JSON with no `@type` — incompatible with iOS. To fix that, we install a custom Gson adapter ([`TdLibJson.java`](../android/src/main/java/com/reactnativetdlib/tdlibclient/TdLibJson.java)) that:

1. Sets `FieldNamingPolicy.LOWER_CASE_WITH_UNDERSCORES` (→ snake_case).
2. Registers a `JsonSerializer<TdApi.Object>` which:
   - Injects `@type` with the lowercase-first-letter class name (e.g. `MessageText` → `"messageText"`).
   - Recursively re-enriches nested `TdApi.Object` fields and `TdApi.Object[]` arrays, so every level of the tree has its `@type`.

The result matches iOS-emitted JSON in names and `@type` markers. `int64` and `bytes` values still differ, see [Known divergences](#known-divergences).

Requests go the other way through the same Gson: `invoke` and `td_json_client_send` re-serialise the JS object and let the `@type` discriminator pick the `TdApi.Function` subclass, so any TDLib function in the bundled schema is accepted. Nested objects are matched by their `@type` the same way. An unknown `@type`, a missing `@type` where the field type is abstract, or an object whose `@type` does not fit the field rejects the request. Such a field must not become `null`: TDLib reads `null` as "none", so a typo in `sendChatAction.action` would cancel the action. `bytes` fields take a base64 string, as in TDLib JSON, or an array of numbers. `@extra` is not a field, so it never reaches `TdApi`. Each high-level method checks the result for `TdApi.Error` and rejects with its code and message, the same way the iOS receive loop does.

## Known divergences

- **Request timeout** — iOS rejects a high-level request that TDLib has not answered within 60 s with `TDLIB_TIMEOUT`. A synchronous `downloadFile` (the default; `synchronous: false` is not exempt), `downloadFileByRemoteId` and an `invoke` of `downloadFile` with `synchronous: true` are exempt and wait for TDLib, as on Android. Android has no general timeout; only `getChats` and `searchChats` reject after 10 s, with `GET_CHATS_TIMEOUT` / `SEARCHCHATS_TIMEOUT`.
- **Requests pending when the client closes** — iOS rejects them with `CLIENT_CLOSED`. On Android TDLib answers them with an error, so they reject with its numeric code.
- **`int64` and `bytes` in Android JSON** — TDLib JSON (iOS) writes `int64` values as strings and `bytes` as base64 strings. Android writes `int64` as JSON numbers, which lose precision above 2^53 in JS, and `bytes` as arrays of numbers. This is the output side only: requests take `int64` as numbers or strings and `bytes` as base64 strings on both platforms.
- **Malformed `invoke` requests** — Android builds a typed `TdApi.Function` before sending, so an unknown `@type` (`Unknown TDLib function: …`) or a value that does not fit the schema (a nested `@type` that is missing or wrong, a non-numeric string where a number belongs) rejects `INVALID_INPUT`. iOS passes the JSON to TDLib as is, and TDLib rejects it with code `400`.
- **Unknown `getChatMessagePosition` filter** — Android parses the filter name first and rejects an unknown one (for example the short form `"photos"`, which becomes `searchMessagesFilterPhotos`) with `INVALID_INPUT`. iOS sends it to TDLib, which rejects it with code `400`.
- **High-level calls on a `td_json_client_create` client** — on iOS the first one (any wrapped method or `invoke`) starts the module's receive loop, so updates arrive on `tdlib-update` from then on and `td_json_client_receive` rejects `RECEIVE_LOOP_ACTIVE`. On Android the result goes straight to the promise and `td_json_client_receive` keeps working.

Historical gotchas that are already fixed:

- **`bytes` in Android requests** — `td_json_client_send` could not parse a function with a `bytes` field, because Gson expected a number array where TDLib JSON has a base64 string. Both forms are accepted now.
- **Bad nested `@type` on Android** — an unknown or mistyped nested `@type` became `null`, and an abstract one (`{"@type": "chatAction"}`) overflowed the stack. Both are rejected now.
- **`getChatMessagePosition` always failed** — it sent `searchMessagesFilterEmpty`, which TDLib does not accept for this function. It now takes a `filter` argument on both platforms.

- **TDLib errors as success on Android** — most Android methods resolved a TDLib `error` object as `{raw: '{"@type":"error",…}'}` or a JSON string. They now reject like iOS, with `code` set to TDLib's numeric error code as a string and `message` set to TDLib's message.
- **Android error codes** — Android used its own codes (`TDLIB_PARAMS_ERROR`, `VERIFY_PHONE_NUMBER_ERROR`, `DOWNLOAD_ERROR`, …) where iOS used TDLib's numeric code, and some methods used `NO_CLIENT` instead of `CLIENT_NOT_INITIALIZED`. Both now use the codes in [Errors](./api-reference.md#errors).
- **Crashes on missing arguments** — iOS threw on `null`/`undefined` strings put into a request, and Android could hit a `NullPointerException`. Both now reject with `INVALID_INPUT`.
- **`getOption` booleans** — iOS returned `"1"`/`"0"`; both platforms now return `"true"`/`"false"`.
- **`getUserFull` on Android** — called `getUser` and returned a `user` object. It now returns `userFullInfo`, as on iOS.
- **`td_json_client_execute` / `getTextEntities` errors** — iOS resolved a TDLib error; both platforms now reject.
- **Failed `startTdLib`** — a call whose parameters TDLib rejected left a half-started client, and the next call resolved `"TDLib already started"` without sending parameters. The failed client is now closed and the next call starts over.
- **`startTdLib` right after `logout`** — resolved `"TDLib already started"` and then lost the client when the close finished. It now waits for the old client to close and starts a new one.
- **Log verbosity** — Android set TDLib's log verbosity to 5 (debug); it is 0 on both platforms.

- **`sendMessage` with reply** — now takes `replyToMessageId` as a third parameter on both platforms.
- **`viewMessages` source** — uses `messageSourceChatHistory` on both platforms; previously Android used `messageSourceChatList`, which TDLib does not treat as "read".
- **`destroy` on iOS** — now calls `td_json_client_destroy` and cleans up the pending-promise table.
- **`authorizationStateClosed` auto-reset** — both platforms destroy the native client on close so the next `startTdLib` starts fresh.
- **`forum_topic_id` width** — cast to `int` on both platforms to match the current TDLib schema.
- **Forum topic on iOS** — `getChatMessagePosition` and `addComment` sent the topic under `message_topic`, a key TDLib ignores, and `getMessageThreadHistory` sent `message_thread_id` instead of `message_id`. iOS now uses `topic_id` and `message_id` like the Android bindings.

## When you call something not yet wrapped

Use `TdLib.invoke({...})` instead of writing platform-specific code. Both platforms accept any TDLib function: iOS passes your JSON to TDLib as is, Android converts it to the matching `TdApi.Function` class by its `@type`. `invoke` resolves with the result and rejects with TDLib's code and message, like the wrapped methods.

```ts
const raw = await TdLib.invoke({'@type': 'getChatFolder', chat_folder_id: 1});
const folder = JSON.parse(raw);
```

`td_json_client_send` takes the same requests but is fire-and-forget: with `startTdLib` running you see only the updates the request causes on `tdlib-update`, not its result and not an error if TDLib rejects it.
