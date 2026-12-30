# API Reference

All methods return `Promise`. Legacy methods resolve with a JSON string; newer methods resolve with a typed `{raw: string}` wrapper (`TdRawResult`) and in some cases extra structured fields. The methods added in 3.1.0 and later resolve with TDLib's result as a JSON string, like `invoke`, or with `true` when TDLib answers `ok`.

Methods with an `options` argument take a plain object. It can be left out or `null`, unknown keys are ignored, and a missing or `null` option takes its default. Anything else in its place (a number, a string, an array, a boolean) rejects `INVALID_INPUT` with `options must be an object` and nothing is sent, so `sendPhoto(chatId, path, replyToMessageId)` fails instead of sending without the reply: write `sendPhoto(chatId, path, {replyToMessageId})`.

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
| `TDLIB_TIMEOUT` | iOS | TDLib did not answer within 60 s. Any wrapped method except a synchronous `downloadFile` (the default) and `downloadFileByRemoteId` can get it, and so can `invoke` except for a `downloadFile` request with `synchronous: true`. Android has no general timeout. |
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
  database_directory?: string;      // default: "tdlib" in Documents (iOS) / files dir (Android)
  files_directory?: string;         // default "": inside database_directory
  database_encryption_key?: string; // base64; default "": not encrypted
  use_file_database?: boolean;      // default true
  use_chat_info_database?: boolean; // default false (use_message_database implies it)
  use_message_database?: boolean;   // default true
  use_secret_chats?: boolean;       // default true
}

interface UserDetails {
  countrycode: string;
  phoneNumber: string;
}
```

The storage parameters go to TDLib's `setTdlibParameters`. Left out (or `""` for the directories) they keep the values of earlier versions, so an existing database opens as before. A parameter of the wrong type rejects `INVALID_INPUT`, and so does a `database_encryption_key` that is not base64.

- `database_directory` picks where the database lives. A new directory is a new, empty database: the user logs in again there.
- `database_encryption_key` encrypts the database. Store the key in the OS keychain; TDLib cannot open the database without it. A key that does not match the database rejects `startTdLib` with code `"401"`. To add, change or remove the key of a running database call `invoke({'@type': 'setDatabaseEncryptionKey', new_encryption_key: base64Key})` (`""` removes it). See the [Cookbook](./cookbook.md#encrypting-the-local-database).
- `use_message_database: false` keeps no chats or messages between launches, and `searchChatMessages` then finds only what is in memory. `use_message_database` implies `use_chat_info_database`, which implies `use_file_database`.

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
| `getChatAdministrators` | `(chatId)` | `Promise<string>` — `chatAdministrators` JSON: `administrators`, each with `user_id`, `custom_title` and `is_owner`. Basic groups, supergroups and channels. |
| `getSupergroupMembers` | `(supergroupId, options?)` | `Promise<string>` — `chatMembers` JSON (`total_count`, `members`). See below. |
| `muteChat` | `(chatId, muteForSeconds)` | `Promise<true>` — mutes the chat's notifications. See below. |

`getSupergroupMembers` takes the **supergroup id**, `chat.type.supergroup_id` of a `chatTypeSupergroup` chat, like `getSupergroup`; a chat id does not work. It needs `supergroupFullInfo.can_get_members` (read it with `invoke({'@type': 'getSupergroupFullInfo', supergroup_id})`). For a basic group, `getBasicGroupFullInfo` lists the members. Options:

| Option | Default | |
|---|---|---|
| `filter` | `"recent"` | `recent`, `contacts`, `administrators`, `search`, `restricted`, `banned`, `mention` or `bots`, which map to `supergroupMembersFilter…`. `restricted` and `banned` need administrator rights. Another name rejects `INVALID_INPUT`. |
| `query` | `""` | Search text for `contacts`, `search`, `restricted`, `banned` and `mention`; the other filters ignore it. |
| `offset` | `0` | Members to skip. For the next page add the number of members you got. |
| `limit` | `200` | Clamped to 1..200. TDLib may return fewer. |

`muteChat` mutes the chat for `muteForSeconds` seconds; `0` unmutes it. TDLib treats any value above 366 days (31,622,400 s) as "forever", and larger numbers are clamped to 2^31 − 1. A value that is not a finite number of at least 0 rejects `INVALID_INPUT`. The call reads the chat with `getChat`, copies its `notification_settings`, sets only `use_default_mute_for = false` and `mute_for`, and sends the result with `setChatNotificationSettings`. The other settings (sound, preview, pinned and mention notifications, stories) stay as they were, including a custom per-chat sound. A TDLib error from either request rejects with its numeric code, for example `400` for an unknown chat. Read the current state from `chat.notification_settings.mute_for`.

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
| `editMessageText` | `(chatId, messageId, text)` | `Promise<string>` — the edited `message` JSON. `text` is plain text (no entities) and must not be empty. Check `messageProperties.can_be_edited` (via `invoke({'@type': 'getMessageProperties', …})`) before offering the edit. |
| `editMessageCaption` | `(chatId, messageId, caption)` | `Promise<string>` — the edited `message` JSON. `caption` is plain text; `""` removes the caption. |
| `forwardMessages` | `(chatId, fromChatId, messageIds, options?)` | `Promise<string>` — `messages` JSON, in the order of `messageIds`; a message that could not be forwarded is `null` there. `messageIds` is a non-empty array of at most 100 ids in increasing order. Options below. |
| `pinChatMessage` | `(chatId, messageId, options?)` | `Promise<true>` — options below. |
| `unpinChatMessage` | `(chatId, messageId)` | `Promise<true>` |
| `sendChatAction` | `(chatId, action)` | `Promise<true>` — shows an action such as "typing…" to the chat. See below. |
| `searchChatMessages` | `(chatId, query, options?)` | `Promise<string>` — `foundChatMessages` JSON (`total_count`, `messages`, `next_from_message_id`). See below. |
| `getMessageLink` | `(chatId, messageId, options?)` | `Promise<string>` — `messageLink` JSON (`link`, `is_public`). Only for messages in supergroups and channels with `messageProperties.can_get_link`; TDLib rejects the others. Works offline. Options below. |
| `getMessageLinkInfo` | `(url)` | `Promise<string>` — `messageLinkInfo` JSON: `is_public`, `chat_id` (`0` if not found), `topic_id`, `message` (may be `null`), `media_timestamp`, `for_album`. `url` is a message link such as `https://t.me/telegram/1`; an empty or non-string `url` rejects `INVALID_INPUT`. |

`forwardMessages` options:

| Option | Default | |
|---|---|---|
| `sendCopy` | `false` | Send copies without a link to the original sender. |
| `removeCaption` | `false` | Drop media captions of the copies. Only with `sendCopy`. |

`pinChatMessage` options:

| Option | Default | |
|---|---|---|
| `disableNotification` | `false` | Pin silently. Telegram never notifies in channels and private chats. |
| `onlyForSelf` | `false` | Pin only for the current user. Private chats only. |

`getMessageLink` options:

| Option | Default | |
|---|---|---|
| `mediaTimestamp` | `0` | Start the video or audio of the message (or of its link preview) at this second. |
| `forAlbum` | `false` | Link the whole album the message belongs to. |
| `inMessageThread` | `false` | Link the message as a channel post comment, in a message thread or in a forum topic. |

`sendChatAction` takes one of `typing`, `recordingVideo`, `uploadingVideo`, `recordingVoiceNote`, `uploadingVoiceNote`, `uploadingPhoto`, `uploadingDocument`, `choosingSticker`, `choosingLocation`, `choosingContact` or `cancel`, which map to `chatActionTyping` … `chatActionCancel`. The `uploading*` actions are sent with progress 0. Any other name rejects `INVALID_INPUT` with the list of valid names. The action is sent to the whole chat (no forum topic). Telegram shows it for about 5 s, so repeat it while the user keeps typing and send `cancel` when they stop.

`searchChatMessages` returns the newest messages first and needs the message database, which `startTdLib` turns on. `query` can be `""`: with a `filter` that lists, say, every photo of the chat. Options:

| Option | Default | |
|---|---|---|
| `fromMessageId` | `0` | Message to start from; `0` starts from the newest. For the next page pass the result's `next_from_message_id` (it is `0` at the end). |
| `offset` | `0` | `0` starts at `fromMessageId`; a negative value also returns `-offset` newer messages. |
| `limit` | `50` | Clamped to 1..100. With a negative `offset` it must be greater than `-offset`. TDLib may return fewer. |
| `filter` | none | A `SearchMessagesFilter` type name such as `"searchMessagesFilterDocument"`, or the same without the prefix (`"document"`). Any filter TDLib defines is accepted. `unreadMention`, `unreadReaction` and `unreadPollVote` need an empty `query` (TDLib rejects `400` otherwise), and `failedToSend` only finds messages in the local database. An unknown name rejects `INVALID_INPUT`. |

## Sending media

| Method | Signature | Returns |
|---|---|---|
| `sendPhoto` | `(chatId, path, options?)` | `Promise<string>` — the `message` JSON. |
| `sendVideo` | `(chatId, path, options?)` | `Promise<string>` — the `message` JSON. |
| `sendDocument` | `(chatId, path, options?)` | `Promise<string>` — the `message` JSON. |
| `sendVoiceNote` | `(chatId, path, options?)` | `Promise<string>` — the `message` JSON. The file must be Opus in an OGG container with one channel, or MP3 or M4A. No waveform is sent. |
| `sendMessageAlbum` | `(chatId, items, options?)` | `Promise<string>` — `messages` JSON (`total_count`, `messages`), one message per item. See below. |

`path` is a local file path (`inputFileLocal`); an empty or missing `path` rejects `INVALID_INPUT`. **On Android a `content://` URI from a picker is not a path**: copy it to a file in the app's cache first and pass that file's path. A `file://` prefix is not part of the path either.

Like `sendMessage`, these resolve with a message that is still being sent: `sending_state` is set and `id` is temporary. TDLib uploads the file, then sends `updateMessageSendSucceeded` (with `old_message_id` and the final message) or `updateMessageSendFailed`. Upload progress comes as `updateFile` for the message's file.

| Option | Methods | |
|---|---|---|
| `caption` | all | Plain text, no entities. Leave out for no caption. |
| `replyToMessageId` | all | A message in the same chat to reply to. `0` or left out for none. |
| `width`, `height` | photo, video | Size in pixels, if known. |
| `duration` | video, voice note | Length in seconds. |
| `supportsStreaming` | video | The video can play while it downloads. Default `false`. |
| `hasSpoiler` | photo, video | Cover the media with a spoiler. Default `false`. |
| `disableContentTypeDetection` | document | Keep the file a document even when Telegram could show it as media. Default `false`. |

`sendMessageAlbum` sends 2 to 10 files as one album. `items` is an array of objects:

| Field | Items | |
|---|---|---|
| `type` | all | `"photo"`, `"video"`, `"document"` or `"audio"`. |
| `path` | all | Local file path, with the same rules as `sendPhoto`. |
| `caption` | all | Plain-text caption of this item. |
| `width`, `height` | photo, video | Size in pixels, if known. |
| `duration` | video, audio | Length in seconds. |

Photos and videos can be mixed in one album. Documents can only be grouped with documents and audio with audio; TDLib rejects other mixes with a TDLib error. Fewer than 2 or more than 10 items, an unknown `type`, an empty `path` or a field of the wrong type rejects `INVALID_INPUT` and nothing is sent. The only option is `replyToMessageId`. The messages resolve while still being sent, as with `sendPhoto`: each one gets its own `updateMessageSendSucceeded`, and all of them share a `media_album_id`.

## Forum topics

| Method | Signature | Returns |
|---|---|---|
| `getForumTopics` | `(chatId, options?)` | `Promise<string>` — `forumTopics` JSON (`total_count`, `topics`, `next_offset_date`, `next_offset_message_id`, `next_offset_forum_topic_id`). |
| `getForumTopicHistory` | `(chatId, forumTopicId, options?)` | `Promise<string>` — `messages` JSON, newest first. |
| `createForumTopic` | `(chatId, name, options?)` | `Promise<string>` — `forumTopicInfo` JSON; its `forum_topic_id` is the new topic. `name` is 1-128 characters. Needs the `can_manage_topics` admin right or the `can_create_topics` member right. |

`getForumTopics` options: `query` (search topic names, default all), `limit` (default 100, clamped to 1..100), and `offsetDate`, `offsetMessageId`, `offsetForumTopicId` for the next page: pass the three `next_offset_*` values of the previous result. TDLib may return fewer topics than `limit`.

`getForumTopicHistory` options: `fromMessageId` (default `0`, the newest message), `offset` (default `0`, or -99..-1 to also get `-offset` newer messages) and `limit` (default 50, clamped to 1..100; with a negative `offset` it must be at least `-offset`).

`createForumTopic` takes `iconColor`, one of `0x6FB9F0`, `0xFFD67E`, `0xCB86DB`, `0x8EEE98`, `0xFF93B2` or `0xFB6F5F`. Another value rejects `INVALID_INPUT`. Without it Telegram picks the color.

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
| `downloadFile` | `(fileId, options?)` | `Promise<TdRawResult>` — `raw` is the `file` JSON. By default **synchronous**: waits for the whole file, with no timeout. With `synchronous: false` it resolves as soon as TDLib started the download and progress arrives as `updateFile`; see the [Cookbook](./cookbook.md#downloading-files-in-the-background). Options below. |
| `downloadFileByRemoteId` | `(remoteId)` | `Promise<TdRawResult>` — synchronous like `downloadFile`, with no timeout. |
| `cancelDownloadFile` | `(fileId, onlyIfPending)` | `Promise<TdRawResult>` |
| `cancelDownloadByRemoteId` | `(remoteId, onlyIfPending)` | `Promise<TdCancelDownloadByRemoteIdResult>` |
| `getFile` | `(fileId)` | `Promise<TdRawResult>` |

`downloadFile` options:

| Option | Default | |
|---|---|---|
| `priority` | `1` | 1 (lowest) to 32. Higher priority files download first. A value outside 1..32 rejects `INVALID_INPUT`. |
| `synchronous` | `true` | `true` resolves when the download finished, failed or was canceled. `false` resolves at once with the file's current state. On iOS only `false` is subject to the 60 s request timeout. |
| `offset` | `0` | Byte offset to start from. |
| `limit` | `0` | Bytes to download from `offset`; `0` downloads to the end. |

A pending synchronous `downloadFile` also resolves when another `downloadFile` for the same file asks for a different `offset` or `limit`.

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
