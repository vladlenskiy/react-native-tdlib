# Cookbook

Practical recipes. All snippets assume you have:

```ts
import TdLib from 'react-native-tdlib';
import {NativeEventEmitter, NativeModules} from 'react-native';
const emitter = new NativeEventEmitter(NativeModules.TdLibModule);
```

---

## Listing chats with live updates

```ts
await TdLib.loadChats(25);
const raw = await TdLib.getChats(25);
const chats = JSON.parse(raw);

emitter.addListener('tdlib-update', e => {
  if (
    e.type === 'updateNewMessage'      ||
    e.type === 'updateChatLastMessage' ||
    e.type === 'updateChatReadInbox'   ||
    e.type === 'updateChatPosition'    ||
    e.type === 'updateNewChat'
  ) {
    refresh(); // debounce in real apps — TDLib bursts many updates at once
  }
});
```

## Pagination

```ts
const PAGE = 25;
let loaded = 0;
let hasMore = true;

async function loadMore() {
  if (!hasMore) return;
  const r = await TdLib.loadChats(PAGE).catch(() => null);
  if (r === 'No more chats to load') hasMore = false;
  loaded += PAGE;
  const chats = JSON.parse(await TdLib.getChats(loaded));
  setChats(chats);
}
```

## Reading message history and marking as read

```ts
const history = await TdLib.getChatHistory(chatId, 0, 40, 0);
const messages = history.map(it => JSON.parse(it.raw_json));

await TdLib.openChat(chatId); // MUST be called so TDLib treats the user as "viewing"
await TdLib.viewMessages(chatId, messages.map(m => m.id), false);
```

`viewMessages` uses `messageSourceChatHistory` internally — meaning TDLib will drop the unread counter and emit `updateChatReadInbox`.

## Sending a message, with reply

```ts
await TdLib.sendMessage(chatId, 'Hello');
await TdLib.sendMessage(chatId, 'Replying to a specific message', messageId);
```

## Sending a photo or a document

`sendPhoto`, `sendVideo`, `sendDocument` and `sendVoiceNote` take a local file path:

```ts
const sent = JSON.parse(
  await TdLib.sendPhoto(chatId, '/path/to/photo.jpg', {
    caption: 'Sunset',
    width: 1280,
    height: 960,
  }),
);

await TdLib.sendDocument(chatId, '/path/to/report.pdf', {
  caption: 'Q3 report',
  replyToMessageId: messageId,
});
```

The resolved message is still uploading: `sent.sending_state` is set and `sent.id` is temporary. Watch for the final message:

```ts
emitter.addListener('tdlib-update', e => {
  if (e.type === 'updateMessageSendSucceeded') {
    const {old_message_id, message} = JSON.parse(e.raw);
    if (old_message_id === sent.id) markSent(message.id);
  } else if (e.type === 'updateMessageSendFailed') {
    const {old_message_id, error} = JSON.parse(e.raw);
    if (old_message_id === sent.id) markFailed(error.message);
  }
});
```

On Android a document picker returns a `content://` URI, which TDLib cannot read. Copy it into the app's cache first (for example with `react-native-fs` or `expo-file-system`) and pass the copy's path. Strip a `file://` prefix as well.

## Sending an album

`sendMessageAlbum` sends 2 to 10 files as one grouped message:

```ts
const album = JSON.parse(
  await TdLib.sendMessageAlbum(chatId, [
    {type: 'photo', path: '/path/to/1.jpg', caption: 'Day one'},
    {type: 'photo', path: '/path/to/2.jpg'},
    {type: 'video', path: '/path/to/3.mp4', duration: 14, width: 1280, height: 720},
  ]),
);
const tempIds = album.messages.map(m => m.id); // one temporary id per item
```

Photos and videos mix freely. Documents only group with documents and audio only with audio, so a batch upload of files looks like this:

```ts
// Up to 10 files per album; TDLib rejects albums that mix kinds.
for (let i = 0; i < paths.length; i += 10) {
  const batch = paths.slice(i, i + 10).map(path => ({type: 'document', path}));
  if (batch.length === 1) {
    await TdLib.sendDocument(chatId, batch[0].path);
  } else {
    await TdLib.sendMessageAlbum(chatId, batch);
  }
}
```

Each message of the album gets its own `updateMessageSendSucceeded`, so track them by `old_message_id` as for a single photo.

## Editing a message

```ts
await TdLib.editMessageText(chatId, messageId, 'Fixed typo');
await TdLib.editMessageCaption(chatId, photoMessageId, 'New caption');
await TdLib.editMessageCaption(chatId, photoMessageId, ''); // remove the caption
```

Both resolve with the edited message JSON. Only some messages can be edited; ask TDLib first:

```ts
const props = JSON.parse(
  await TdLib.invoke({
    '@type': 'getMessageProperties',
    chat_id: chatId,
    message_id: messageId,
  }),
);
if (props.can_be_edited) showEditButton();
```

## Forwarding messages

```ts
const result = JSON.parse(
  await TdLib.forwardMessages(targetChatId, sourceChatId, [101, 102, 105]),
);
const failed = result.messages.filter(m => m === null).length;

// Send copies without the "Forwarded from" header and without captions:
await TdLib.forwardMessages(targetChatId, sourceChatId, [101], {
  sendCopy: true,
  removeCaption: true,
});
```

Pass the ids in increasing order, at most 100 per call.

## Pinning a message

```ts
await TdLib.pinChatMessage(chatId, messageId, {disableNotification: true});
await TdLib.unpinChatMessage(chatId, messageId);
```

## Muting a chat

```ts
await TdLib.muteChat(chatId, 8 * 60 * 60);       // 8 hours
await TdLib.muteChat(chatId, 366 * 86400 + 1);   // forever: more than 366 days
await TdLib.muteChat(chatId, 0);                 // unmute
```

`muteChat` changes only the mute duration and keeps the chat's other notification settings (sound, preview, stories, mentions) as they are. To change those, send the whole `chatNotificationSettings` object with `invoke({'@type': 'setChatNotificationSettings', …})`. The current state is in `chat.notification_settings.mute_for` and arrives in `updateChatNotificationSettings`.

## Message links

```ts
const {link} = JSON.parse(await TdLib.getMessageLink(chatId, messageId));
// "https://t.me/somechannel/123", or "https://t.me/c/…" for a private chat

// Start a video at 1:30:
const timed = JSON.parse(
  await TdLib.getMessageLink(chatId, videoMessageId, {mediaTimestamp: 90}),
);
```

Links exist only for messages in supergroups and channels; check `can_get_link` of `getMessageProperties` first. To open a link someone sent:

```ts
const info = JSON.parse(await TdLib.getMessageLinkInfo('https://t.me/telegram/1'));
if (info.chat_id !== 0) {
  openChat(info.chat_id, info.message?.id); // message is null when TDLib could not load it
}
```

## Reactions

```ts
await TdLib.addMessageReaction(chatId, messageId, '❤️');
await TdLib.removeMessageReaction(chatId, messageId, '❤️');

// Who reacted?
const r = await TdLib.getAddedReactions(chatId, messageId);
```

Watch `updateMessageInteractionInfo` to keep local state in sync when others react.

## Typing indicator

Outgoing — Telegram shows the action for about 5 s, so repeat it every few seconds while the user types, and cancel it when they stop or send:

```ts
let lastTyping = 0;
function onChangeText(text: string) {
  const now = Date.now();
  if (text.length > 0 && now - lastTyping > 4000) {
    lastTyping = now;
    TdLib.sendChatAction(chatId, 'typing').catch(() => {});
  }
}

function onSend() {
  lastTyping = 0;
  TdLib.sendChatAction(chatId, 'cancel').catch(() => {});
}
```

Other actions: `recordingVideo`, `uploadingVideo`, `recordingVoiceNote`, `uploadingVoiceNote`, `uploadingPhoto`, `uploadingDocument`, `choosingSticker`, `choosingLocation`, `choosingContact`.

Incoming — subscribe to `updateChatAction` and show "typing…" in the chat header:

```ts
emitter.addListener('tdlib-update', e => {
  if (e.type !== 'updateChatAction') return;
  const {chat_id, sender_id, action} = JSON.parse(e.raw);
  const isCancel = action['@type'] === 'chatActionCancel';
  // update your local "who is typing" map for chat_id / sender_id.user_id
});
```

TDLib sends `chatActionCancel` to clear; also apply a ~5s timeout as a safety net.

## Downloading files in the background

`TdLib.downloadFile(id)` waits for the download to complete before resolving. That suits a one-off download, but a chat list with 25+ avatars would keep a pending promise per file.

For UI previews, subscribe to `updateFile` first, then start the download with `synchronous: false`. Subscribing after the `await` can miss the updates that arrive in between, including the last one for a small file.

```ts
const showFile = file => {
  setProgress(file.local.downloaded_size / (file.size || file.expected_size || 1));
  if (!file.local.is_downloading_completed) return false;
  const uri = file.local.path.startsWith('file://')
    ? file.local.path
    : `file://${file.local.path}`;
  setLocalPath(uri); // <Image source={{uri}} />
  return true;
};

const subscription = emitter.addListener('tdlib-update', e => {
  if (e.type !== 'updateFile') return;
  const {file} = JSON.parse(e.raw);
  if (file.id === fileId && showFile(file)) subscription.remove();
});

try {
  const {raw} = await TdLib.downloadFile(fileId, {synchronous: false, priority: 16});
  const started = JSON.parse(raw); // the file as TDLib has it right now
  // An already local file may get no updateFile at all.
  if (showFile(started)) subscription.remove();
} catch (e) {
  subscription.remove();
  throw e;
}
```

The call resolves as soon as TDLib accepted the download and rejects when TDLib refuses, for example for an unknown file id. If the file is already local, `started.local.is_downloading_completed` is `true` and no `updateFile` may follow, which is why the code checks `started` too. `priority` goes from 1 (default) to 32; give visible items a higher one. `offset` and `limit` download a byte range, for example the start of a video.

## Showing a photo bubble

Inside a TDLib message object (`content['@type'] === 'messagePhoto'`):

```ts
const photo = content.photo;                    // {sizes: [...], minithumbnail: {...}}
const size  = photo.sizes?.find(s => s.type === 'x') ?? photo.sizes?.[0];
const fileId = size?.photo?.id;

// Trigger download as above. While waiting, show the minithumbnail:
const placeholder = photo.minithumbnail?.data
  ? `data:image/jpeg;base64,${photo.minithumbnail.data}`
  : undefined;
```

## Options

```ts
await TdLib.setOption('online', {type: 'boolean', value: true});

const version = await TdLib.getOption('version');
// '1.8.71', etc. All values are returned as strings:
// booleans as 'true'/'false', integers as decimal digits, null for empty.
```

Available types: `string`, `integer`, `boolean`, `empty` (reset a previously set option).

## Searching chats

```ts
const raw = await TdLib.searchChats('Durov', 10);
const results = JSON.parse(raw); // array of full chat objects
```

Use `searchPublicChat(username)` for exact `@username` lookups.

## Searching inside a chat

```ts
const found = JSON.parse(await TdLib.searchChatMessages(chatId, 'invoice'));
console.log(found.total_count, found.messages.length);

// A "Files" tab: every document, newest first, 30 per page.
let from = 0;
async function nextPage() {
  const page = JSON.parse(
    await TdLib.searchChatMessages(chatId, '', {
      filter: 'document',
      fromMessageId: from,
      limit: 30,
    }),
  );
  from = page.next_from_message_id; // 0 when there is nothing more
  return page.messages;
}
```

`filter` takes the short name (`photoAndVideo`, `url`, `voiceNote`, `pinned`, …) or the full `searchMessagesFilter…` type.

## Group administrators and members

```ts
const {administrators} = JSON.parse(await TdLib.getChatAdministrators(chatId));
const ownerId = administrators.find(a => a.is_owner)?.user_id;
```

`getSupergroupMembers` takes the supergroup id from the chat type, not the chat id:

```ts
const chat = JSON.parse((await TdLib.getChat(chatId)).raw);
if (chat.type['@type'] === 'chatTypeSupergroup') {
  const supergroupId = chat.type.supergroup_id;

  // Page through everyone, 200 at a time.
  let offset = 0;
  for (;;) {
    const page = JSON.parse(
      await TdLib.getSupergroupMembers(supergroupId, {offset, limit: 200}),
    );
    addMembers(page.members); // member_id, status, joined_chat_date, …
    offset += page.members.length;
    if (page.members.length === 0 || offset >= page.total_count) break;
  }

  // Search by name, or list the bots.
  const found = JSON.parse(
    await TdLib.getSupergroupMembers(supergroupId, {filter: 'search', query: 'anna'}),
  );
  const bots = JSON.parse(
    await TdLib.getSupergroupMembers(supergroupId, {filter: 'bots'}),
  );
}
```

Telegram returns members only when `supergroupFullInfo.can_get_members` is true, which for channels usually means you are an administrator. For a basic group (`chatTypeBasicGroup`) read `members` of `invoke({'@type': 'getBasicGroupFullInfo', basic_group_id})`.

## Forum topics

```ts
// List topics, page by page.
let offsets = {};
const page = JSON.parse(await TdLib.getForumTopics(chatId, {limit: 50, ...offsets}));
const topics = page.topics.map(t => t.info); // forum_topic_id, name, icon, …
offsets = {
  offsetDate: page.next_offset_date,
  offsetMessageId: page.next_offset_message_id,
  offsetForumTopicId: page.next_offset_forum_topic_id,
};

// Read one topic.
const history = JSON.parse(
  await TdLib.getForumTopicHistory(chatId, topics[0].forum_topic_id, {limit: 30}),
);

// Create a topic (needs the right to manage or create topics).
const info = JSON.parse(
  await TdLib.createForumTopic(chatId, 'Releases', {iconColor: 0x8eee98}),
);
```

The icon color must be one of `0x6FB9F0`, `0xFFD67E`, `0xCB86DB`, `0x8EEE98`, `0xFF93B2`, `0xFB6F5F`. To write into a topic, pass `info.forum_topic_id` as the `threadId` of `addComment`.

## Encrypting the local database

TDLib keeps chats, messages and the session in a local database. Pass `database_encryption_key` to `startTdLib` to encrypt it. The key is a base64 string; generate 32 random bytes once and keep them in the OS keychain (for example with `react-native-keychain` or `expo-secure-store`):

```ts
async function getDatabaseKey(): Promise<string> {
  let key = await loadKeyFromKeychain();      // your secure storage
  if (!key) {
    key = toBase64(randomBytes(32));          // e.g. expo-crypto getRandomBytes
    await saveKeyToKeychain(key);
  }
  return key;
}

await TdLib.startTdLib({
  api_id: 12345678,
  api_hash: 'your_api_hash',
  database_encryption_key: await getDatabaseKey(),
});
```

TDLib needs the same key on every launch. A wrong key rejects `startTdLib` with code `"401"`; if the key is lost, the only way out is a new database and a new login: start with a new `database_directory`, or delete the old database directory with a file-system library first. `destroy` cannot help here, because a failed `startTdLib` leaves no client to call it on.

The key passed to `startTdLib` must match the existing database, so an app that already has an unencrypted database keeps starting without a key and encrypts it once:

```ts
await TdLib.startTdLib({api_id, api_hash}); // no key yet
await TdLib.invoke({
  '@type': 'setDatabaseEncryptionKey',
  new_encryption_key: await getDatabaseKey(),
});
// Remember that it is encrypted: from the next launch on, pass
// database_encryption_key to startTdLib.
```

The same call with another key changes it, and `new_encryption_key: ''` removes it.

Other storage parameters: `database_directory` and `files_directory` move the database and the files (a new directory is a fresh, logged-out database), and `use_message_database: false` keeps no chats or messages on disk between launches. See [`TdLibParameters`](./api-reference.md#authorization).

## Executing synchronous TDLib functions

Some TDLib functions are pure helpers that run synchronously and don't need a login. Use `td_json_client_execute`; it still needs a client, so call `startTdLib` (or `td_json_client_create`) first:

```ts
const res = await TdLib.td_json_client_execute({
  '@type': 'getTextEntities',
  text: 'Check @telegram and https://telegram.org',
});
const entities = JSON.parse(res).entities;
```

If TDLib returns an `error` object, the promise rejects with TDLib's code and message.

Or use the dedicated helper, which also works before `startTdLib`:

```ts
const res = await TdLib.getTextEntities(
  'Check @telegram and https://telegram.org',
);
const entities = JSON.parse(res).entities;
```

## Calling anything TDLib supports

If a function isn't wrapped with a dedicated method, call it with `invoke`. It resolves with TDLib's result as a JSON string and rejects with TDLib's code and message when the request fails:

```ts
await TdLib.invoke({
  '@type': 'setChatTitle',
  chat_id: chatId,
  title: 'New title',
}); // '{"@type":"ok"}'

const found = JSON.parse(
  await TdLib.invoke({
    '@type': 'searchMessages',
    chat_list: null,
    query: 'invoice',
    offset: '',
    limit: 20,
    filter: {'@type': 'searchMessagesFilterDocument'},
    chat_type_filter: null,
    min_date: 0,
    max_date: 0,
  }),
);
console.log(found.total_count, found.messages.length);
```

The request uses TDLib JSON: `@type` names the function, fields are snake_case, nested objects carry their own `@type`. The library sets `@extra` itself, so leave it out. See the [TDLib API docs](https://core.telegram.org/tdlib/docs/td__api_8h.html) for the full list, and [Calling any TDLib function](./api-reference.md#calling-any-tdlib-function) for the details.

`td_json_client_send` still exists for fire-and-forget calls: it resolves once the request is queued, and TDLib's answer (or error) is not delivered.
