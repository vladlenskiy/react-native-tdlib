# API Reference

All methods return `Promise`. Legacy methods resolve with a JSON string; newer methods resolve with a typed `{raw: string}` wrapper (`TdRawResult`) and in some cases extra structured fields.

The authoritative contract is [`index.d.ts`](../index.d.ts). This page is a readable overview grouped by purpose.

## Errors

A rejected promise carries a string `code` and a `message`. These codes mean the same on iOS and Android:

| `code` | When |
|---|---|
| `"400"`, `"404"`, `"429"`, … | TDLib answered the request with an `error` object. `code` is TDLib's numeric error code as a string and `message` is TDLib's error text (for example `PHONE_CODE_INVALID`). |
| `CLIENT_NOT_INITIALIZED` | There is no TDLib client: `startTdLib` (or `td_json_client_create`) has not run yet, or `logout`/`destroy` closed the client. The message is `TDLib client is not initialized`. |
| `INVALID_INPUT` | A required argument is missing, `null`, empty or of the wrong type. Nothing is sent to TDLib. |
| `MODULE_INVALIDATED` | The React Native runtime is reloading or tearing the module down. |

A TDLib error never resolves as success, so a resolved `raw` never holds `"@type":"error"`.

Some codes come from one platform only, or from one method:

| `code` | Platform | When |
|---|---|---|
| `CLIENT_CLOSED` | iOS | The client closed (after `logout`, `destroy` or a failed `startTdLib`) while the request was still waiting for TDLib. Any pending request can get it. On Android TDLib answers such requests itself, so they reject with a numeric TDLib code. |
| `TDLIB_TIMEOUT` | iOS | TDLib did not answer within 60 s. Any wrapped method except `downloadFile` and `downloadFileByRemoteId` can get it, and so can `invoke` except for a `downloadFile` request with `synchronous: true`. Android has no general timeout. |
| `GET_CHATS_TIMEOUT`, `SEARCHCHATS_TIMEOUT` | Android | `getChats` / `searchChats` did not get the details of every chat within 10 s. |
| `RECEIVE_LOOP_ACTIVE`, `RECEIVE_ERROR` | both | `td_json_client_receive`, see [Low-level JSON client](#low-level-json-client). |
| `*_EXCEPTION`, `*_ERROR` and similar | both | An unexpected native exception or a JSON conversion failure. The names differ between platforms; treat them as internal errors. |

```js
try {
  await TdLib.verifyPhoneNumber(code);
} catch (e) {
  if (e.code === '400' && e.message === 'PHONE_CODE_INVALID') {
    // ask for the code again
  }
}
```

## Authorization

| Method | Signature | Returns |
|---|---|---|
| `startTdLib` | `(params: TdLibParameters)` | `Promise<string>` — resolves `"TDLib already started"` when a client is running and TDLib accepted its parameters. If an earlier call failed, that client is discarded and this call starts a new one. During `logout`/`destroy` it waits for the old client to close, then starts a new one. |
| `login` | `(details: UserDetails)` | `Promise<string>` — submits phone number. |
| `verifyPhoneNumber` | `(code: string)` | `Promise<string>` |
| `verifyPassword` | `(password: string)` | `Promise<string>` |
| `getAuthorizationState` | `()` | `Promise<string>` — JSON `{@type: "authorizationState..."}`. |
| `getProfile` | `()` | `Promise<string>` — JSON of current `user`. |
| `logout` | `()` | `Promise<string>` — TDLib then closes the native client; a `startTdLib` called meanwhile waits for the close and starts a fresh client. |
| `destroy` | `()` | `Promise<string>` — deletes **all** local TDLib data. |

```ts
interface TdLibParameters {
  api_id: number;
  api_hash: string;
  system_language_code?: string;
  device_model?: string;
  system_version?: string;
  application_version?: string;
  use_test_dc?: boolean; // Telegram test DCs; numbers 99966XYYYY log in with code XXXXX
}

interface UserDetails {
  countrycode: string;
  phoneNumber: string;
}
```

## Chats

| Method | Signature | Returns |
|---|---|---|
| `loadChats` | `(limit: number)` | `Promise<string>` — resolves `"No more chats to load"` when you've reached the end. |
| `getChats` | `(limit: number)` | `Promise<string>` — JSON array of full chat objects. |
| `getChat` | `(chatId: number)` | `Promise<TdRawResult>` |
| `openChat` | `(chatId: number)` | `Promise<TdRawResult>` — tells TDLib the user is viewing this chat. |
| `closeChat` | `(chatId: number)` | `Promise<{success: boolean}>` |
| `searchChats` | `(query: string, limit: number)` | `Promise<string>` — JSON array of full chat objects matching query. |
| `searchPublicChat` | `(username: string)` | `Promise<string>` — lookup `@username`. |
| `joinChat` | `(chatId: number)` | `Promise<TdRawResult>` — `raw` is a `chatJoinResult*` object (`chatJoinResultSuccess`, `chatJoinResultRequestSent`, …). |
| `leaveChat` | `(chatId: number)` | `Promise<TdRawResult>` |
| `createPrivateChat` | `(userId: number)` | `Promise<string>` |
| `getChatMember` | `(chatId: number, userId: number)` | `Promise<TdRawResult>` |
| `getSupergroup` | `(supergroupId: number)` | `Promise<TdRawResult>` |

## Messages

| Method | Signature | Returns |
|---|---|---|
| `sendMessage` | `(chatId, text, replyToMessageId?)` | `Promise<TdRawResult>` — `replyToMessageId` is optional; pass `0`/omit for a plain message. |
| `getMessage` | `(chatId, messageId)` | `Promise<TdRawResult>` |
| `getChatHistory` | `(chatId, fromMessageId, limit, offset)` | `Promise<Array<{raw_json: string}>>` |
| `getMessagesCompat` | `(chatId, messageIds)` | `Promise<string>` — bulk fetch. |
| `viewMessages` | `(chatId, messageIds, forceRead)` | `Promise<string>` — marks messages as read using `messageSourceChatHistory`. |
| `getChatMessagePosition` | `(chatId, messageId, threadId, filter)` | `Promise<{raw: string, count?: number}>` — approximate 1-based position of the message among chat messages that match `filter`. `filter` is a `SearchMessagesFilter` type name such as `"searchMessagesFilterPhotoAndVideo"`, or the same without the prefix (`"photoAndVideo"`). It is required: TDLib does not accept `searchMessagesFilterEmpty`, `searchMessagesFilterUnreadMention`, `searchMessagesFilterUnreadReaction`, `searchMessagesFilterUnreadPollVote` or `searchMessagesFilterFailedToSend` here, and these (or no filter) reject `INVALID_INPUT`. An unknown filter name rejects `INVALID_INPUT` on Android and TDLib error `400` on iOS. `threadId` is a forum topic id, `0` for the whole chat. |
| `getMessageThread` | `(chatId, messageId)` | `Promise<TdRawResult>` |
| `getMessageThreadHistory` | `(chatId, threadId, fromMessageId, offset, limit)` | `Promise<TdRawResult>` |
| `deleteMessages` | `(chatId, messageIds, revoke?)` | `Promise<boolean>` — deletes one or more messages; `revoke` defaults to `true` (delete for everyone when TDLib allows it). |

## Comments (channel / forum threads)

| Method | Signature | Returns |
|---|---|---|
| `addComment` | `(chatId, threadId, replyToMessageId, text)` | `Promise<string>` — `threadId` is a forum topic id (`messageTopicForum`); pass `0` for no topic. |
| `addChannelComment` | `(chatId, messageThreadId, text, replyToMessageId?)` | `Promise<string>` — comment under a channel post (`messageTopicThread`). See below. |
| `deleteComment` | `(chatId, messageId)` | `Promise<boolean>` |

Comments on a channel post live in the channel's linked discussion group,
not in the channel. Call `getMessageThread(channelChatId, postMessageId)`
first and pass the `chat_id` and `message_thread_id` from its result:

```js
const thread = JSON.parse((await TdLib.getMessageThread(channelId, postId)).raw);
await TdLib.addChannelComment(thread.chat_id, thread.message_thread_id, 'Nice post');
```

`addComment` and `getChatMessagePosition` send their `threadId` as a forum
topic id, which TDLib defines as a 32-bit integer, so they cannot address a
channel comment thread. Message thread ids are 53-bit. TDLib's
`getChatMessagePosition` does not support message threads at all, so there is
no position lookup for channel comments; page through
`getMessageThreadHistory` instead.

## Reactions

| Method | Signature | Returns |
|---|---|---|
| `addMessageReaction` | `(chatId, messageId, emoji)` | `Promise<string>` |
| `removeMessageReaction` | `(chatId, messageId, emoji)` | `Promise<string>` |
| `getAddedReactions` | `(chatId, messageId)` | `Promise<TdRawResult>` |

## Users

| Method | Signature | Returns |
|---|---|---|
| `getUserProfile` | `(userId)` | `Promise<string>` |
| `getUserFull` | `(userId)` | `Promise<string>` — JSON of TDLib `userFullInfo` (bio, personal photo, block state, …). Use `getUserProfile` for the `user` object. |
| `getUserProfilePhotos` | `(userId, offset, limit)` | `Promise<string>` |
| `getUsersCompat` | `(userIds: number[])` | `Promise<string>` — bulk. |

## Files

| Method | Signature | Returns |
|---|---|---|
| `downloadFile` | `(fileId)` | `Promise<TdRawResult>` — **synchronous**; waits for the whole file, with no timeout. For UI avatars/previews prefer fire-and-forget via `td_json_client_send` — see the [Cookbook](./cookbook.md#downloading-files-fire-and-forget). |
| `downloadFileByRemoteId` | `(remoteId)` | `Promise<TdRawResult>` — synchronous like `downloadFile`, with no timeout. |
| `cancelDownloadFile` | `(fileId, onlyIfPending)` | `Promise<TdRawResult>` |
| `cancelDownloadByRemoteId` | `(remoteId, onlyIfPending)` | `Promise<TdCancelDownloadByRemoteIdResult>` |
| `getFile` | `(fileId)` | `Promise<TdRawResult>` |

## Options

| Method | Signature | Returns |
|---|---|---|
| `getOption` | `(name: string)` | `Promise<string \| null>` — value is coerced to string: booleans as `"true"`/`"false"`, integers as decimal digits, `null` for empty. |
| `setOption` | `(name: string, value: SetOptionValue)` | `Promise<string>` |

```ts
interface SetOptionValue {
  type: 'string' | 'integer' | 'boolean' | 'empty';
  value?: string | number | boolean;
}
```

## Events & utilities

| Method | Signature | Notes |
|---|---|---|
| `addListener` | `(eventName: string)` | `RCTEventEmitter` glue — required by RN. |
| `removeListeners` | `(count: number)` | same. |
| `echoToJs` | `(payload)` | Round-trips a value through native and back. Useful for bridge sanity checks. |

## Calling any TDLib function

`invoke` sends any TDLib function and resolves with its result. Use it for functions that have no dedicated method, such as `getChatFolder`, `registerDevice` or `searchMessages`.

| Method | Signature | Returns |
|---|---|---|
| `invoke` | `(request: object)` | `Promise<string>` — the TDLib result as a JSON string. Rejects with the TDLib code and message on a TDLib error, `INVALID_INPUT` when `request` is not an object or has no string `@type`, and `CLIENT_NOT_INITIALIZED` without a client. |

```js
const folder = JSON.parse(
  await TdLib.invoke({'@type': 'getChatFolder', chat_folder_id: 1}),
);
console.log(folder.name.text.text);
```

`request` is the function in [TDLib JSON form](https://core.telegram.org/tdlib/docs/td__api_8h.html): `@type` names the function, the other keys are its fields in snake_case, nested objects carry their own `@type`. `invoke` works with a client from `startTdLib` or `td_json_client_create`. On iOS, as with every high-level method, the first call on a `td_json_client_create` client starts the module's receive loop: updates then arrive on `tdlib-update` and `td_json_client_receive` rejects `RECEIVE_LOOP_ACTIVE`.

- **`@extra` belongs to the library.** It uses `@extra` to match the answer to the promise, so a caller's `@extra` is ignored and the result has none.
- **Timeout.** On iOS the 60 s request timeout applies (`TDLIB_TIMEOUT`), except to `downloadFile` with `synchronous: true`, which waits for the whole file. Android has no timeout.
- **Bad requests.** Android converts the request to a typed TDLib function before sending it, so an unknown `@type` (`Unknown TDLib function: …`) or a value that does not fit the schema (a nested `@type` that is missing or wrong, a non-numeric string where a number belongs) rejects `INVALID_INPUT`. iOS passes the JSON to TDLib, which rejects such a request with code `400`.
- **`int64` and `bytes`.** Both platforms take `int64` fields as numbers or strings; pass values above 2^53 as strings, since JS numbers lose precision there. Pass `bytes` fields as base64 strings. In the result Android writes both differently from iOS, see [Platform Parity](./platform-parity.md#known-divergences).

## Low-level JSON client

For low-level mode (your own receive loop) and fire-and-forget requests. To get a function's result, use [`invoke`](#calling-any-tdlib-function).

| Method | Signature | Notes |
|---|---|---|
| `td_json_client_create` | `()` | Creates a client without sending parameters (low-level mode). `startTdLib` creates its own client; don't mix the two. |
| `td_json_client_execute` | `(request)` | Synchronous. Works before login, but needs a client (`startTdLib` or `td_json_client_create`), else rejects `CLIENT_NOT_INITIALIZED`. Rejects with the TDLib code and message when TDLib returns an error. |
| `td_json_client_send` | `(request)` | **Fire-and-forget.** Resolves `"Request sent successfully"` once the request is queued. With `startTdLib` running, TDLib's answer to the request is not delivered; only the updates it causes arrive on `tdlib-update`. Use `invoke` when you need the answer. |
| `td_json_client_receive` | `()` | Low-level mode only: returns the next response or update from a client made with `td_json_client_create`, waiting up to 10 s (rejects `RECEIVE_ERROR` when nothing came). Rejects with `RECEIVE_LOOP_ACTIVE` while `startTdLib` is running. |

## Text helpers

| Method | Signature | Returns |
|---|---|---|
| `getTextEntities` | `(text: string)` | `Promise<string>` — parses Telegram entities like mentions, hashtags, bot commands, and URLs from plain text. Works before `startTdLib`. Rejects with the TDLib code and message on a TDLib error. |

## Result types

```ts
interface TdRawResult {
  raw: string; // raw TDLib JSON string
}

interface TdChatHistoryItem {
  raw_json: string; // raw TDLib JSON of a single message
}

interface TdChatMessagePositionResult extends TdRawResult {
  count?: number;
}

interface TdCancelDownloadByRemoteIdResult extends TdRawResult {
  tdFileId?: number;
  remoteFileId?: string;
  error?: string;
  message?: string;
}

interface TdLibUpdateEvent {
  type: string; // e.g. "updateNewMessage"
  raw:  string; // raw TDLib JSON
}
```
