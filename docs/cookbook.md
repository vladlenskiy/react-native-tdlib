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
