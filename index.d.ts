/**
 * Errors: every method rejects with a string `code` and a `message`.
 * A TDLib error rejects with TDLib's numeric error code as a string
 * (e.g. "400") and TDLib's message; it never resolves as success.
 * Local failures use CLIENT_NOT_INITIALIZED, INVALID_INPUT and
 * MODULE_INVALIDATED. These codes are the same on iOS and Android; a few
 * others are platform-specific (iOS CLIENT_CLOSED and TDLIB_TIMEOUT, see
 * docs/api-reference.md#errors).
 *
 * Options: methods with an `options` argument take a plain object. It can be
 * left out or null; anything else (a number, a string, an array) rejects
 * INVALID_INPUT "options must be an object" and nothing is sent.
 */
declare module "react-native-tdlib" {
  // ==================== Input Types ====================

  export interface UserDetails {
    countrycode: string;
    phoneNumber: string;
  }

  export interface TdLibParameters {
    api_id: number;
    api_hash: string;
    system_language_code?: string;
    device_model?: string;
    system_version?: string;
    application_version?: string;
    /**
     * Connect to Telegram's test data centers instead of production.
     * Test DCs accept phone numbers 99966XYYYY (X = DC id 1-3) with the
     * login code XXXXX. Defaults to false.
     */
    use_test_dc?: boolean;
    /**
     * Directory of the TDLib database. Omit or "" for the default: "tdlib"
     * in the app's Documents directory on iOS and in its files directory on
     * Android. A new directory starts a new, logged-out database.
     */
    database_directory?: string;
    /** Directory for downloaded and uploaded files; "" (default) uses database_directory. */
    files_directory?: string;
    /**
     * Database encryption key as a base64 string; "" (default) for none.
     * Keep it in the OS keychain. A key that does not match the existing
     * database rejects with code "401"; a string that is not base64
     * rejects INVALID_INPUT. Change it later with invoke
     * setDatabaseEncryptionKey.
     */
    database_encryption_key?: string;
    /** Keep file information between restarts. Defaults to true. */
    use_file_database?: boolean;
    /**
     * Keep users, groups, supergroups and secret chats between restarts.
     * Defaults to false, but use_message_database implies it.
     */
    use_chat_info_database?: boolean;
    /**
     * Keep chats and messages between restarts. Defaults to true;
     * searchChatMessages needs it.
     */
    use_message_database?: boolean;
    /** Support secret chats. Defaults to true. */
    use_secret_chats?: boolean;
  }

  /** Options shared by sendPhoto, sendVideo, sendDocument and sendVoiceNote. */
  export interface SendMediaOptions {
    /** Plain-text caption; entities are not parsed. */
    caption?: string;
    /** Message in the same chat to reply to; 0 or omitted for none. */
    replyToMessageId?: number;
  }

  export interface SendPhotoOptions extends SendMediaOptions {
    /** Photo width in pixels; 0 or omitted if unknown. */
    width?: number;
    /** Photo height in pixels; 0 or omitted if unknown. */
    height?: number;
    /** Cover the photo with a spoiler animation. Defaults to false. */
    hasSpoiler?: boolean;
  }

  export interface SendVideoOptions extends SendMediaOptions {
    /** Duration in seconds. */
    duration?: number;
    width?: number;
    height?: number;
    /** The video can be played while it downloads. Defaults to false. */
    supportsStreaming?: boolean;
    /** Cover the video with a spoiler animation. Defaults to false. */
    hasSpoiler?: boolean;
  }

  export interface SendDocumentOptions extends SendMediaOptions {
    /**
     * Keep the file a document even when Telegram could show it as a photo,
     * video or audio. Defaults to false.
     */
    disableContentTypeDetection?: boolean;
  }

  export interface SendVoiceNoteOptions extends SendMediaOptions {
    /** Duration in seconds. No waveform is sent. */
    duration?: number;
  }

  /** Media kinds sendMessageAlbum accepts. */
  export type AlbumItemType = "photo" | "video" | "document" | "audio";

  /** One message of an album. */
  export interface AlbumItem {
    type: AlbumItemType;
    /** Local file path, as for sendPhoto. */
    path: string;
    /** Plain-text caption of this item; entities are not parsed. */
    caption?: string;
    /** Width in pixels; photo and video. */
    width?: number;
    /** Height in pixels; photo and video. */
    height?: number;
    /** Duration in seconds; video and audio. */
    duration?: number;
  }

  export interface SendMessageAlbumOptions {
    /** Message in the same chat to reply to; 0 or omitted for none. */
    replyToMessageId?: number;
  }

  export interface ForwardMessagesOptions {
    /** Send copies without a link to the original sender. Defaults to false. */
    sendCopy?: boolean;
    /** Drop media captions of the copies; needs sendCopy. Defaults to false. */
    removeCaption?: boolean;
  }

  export interface PinChatMessageOptions {
    /**
     * Do not notify chat members. Telegram never notifies in channels and
     * private chats. Defaults to false.
     */
    disableNotification?: boolean;
    /** Pin only for the current user; private chats only. Defaults to false. */
    onlyForSelf?: boolean;
  }

  /** Actions sendChatAction accepts; they map to chatActionTyping ... chatActionCancel. */
  export type ChatActionName =
    | "typing"
    | "recordingVideo"
    | "uploadingVideo"
    | "recordingVoiceNote"
    | "uploadingVoiceNote"
    | "uploadingPhoto"
    | "uploadingDocument"
    | "choosingSticker"
    | "choosingLocation"
    | "choosingContact"
    | "cancel";

  /** Short names of every SearchMessagesFilter, for searchChatMessages. */
  export type SearchMessagesFilterName =
    | ChatMessagePositionFilterName
    | "empty"
    | "unreadMention"
    | "unreadReaction"
    | "unreadPollVote"
    | "failedToSend";

  /**
   * A TDLib SearchMessagesFilter type name, such as
   * "searchMessagesFilterDocument", or its short form ("document").
   */
  export type SearchMessagesFilter =
    | SearchMessagesFilterName
    | `searchMessagesFilter${Capitalize<SearchMessagesFilterName>}`;

  export interface SearchChatMessagesOptions {
    /** Message to start from; 0 (default) starts from the newest message. */
    fromMessageId?: number;
    /**
     * 0 (default) starts exactly at fromMessageId; a negative value also
     * returns -offset newer messages.
     */
    offset?: number;
    /** 1 to 100, default 50. With a negative offset it must exceed -offset. */
    limit?: number;
    /**
     * Only messages of this kind. Omit to search all messages. The unread*
     * filters need an empty query; failedToSend reads the local database only.
     * An unknown name rejects INVALID_INPUT.
     */
    filter?: SearchMessagesFilter;
  }

  export interface GetForumTopicsOptions {
    /** Search the topic names; omit or "" for all topics. */
    query?: string;
    /** 1 to 100, default 100. */
    limit?: number;
    /** next_offset_date from the previous page; 0 or omitted for the first page. */
    offsetDate?: number;
    /** next_offset_message_id from the previous page. */
    offsetMessageId?: number;
    /** next_offset_forum_topic_id from the previous page. */
    offsetForumTopicId?: number;
  }

  export interface GetForumTopicHistoryOptions {
    /** Message to start from; 0 (default) starts from the newest message. */
    fromMessageId?: number;
    /** 0 (default) or -99..-1 to also get -offset newer messages. */
    offset?: number;
    /** 1 to 100, default 50. With a negative offset it must be at least -offset. */
    limit?: number;
  }

  /** The topic icon colors Telegram accepts (RGB). */
  export type ForumTopicIconColor =
    | 0x6fb9f0
    | 0xffd67e
    | 0xcb86db
    | 0x8eee98
    | 0xff93b2
    | 0xfb6f5f;

  export interface CreateForumTopicOptions {
    /**
     * Icon color, one of the six Telegram colors; another value rejects
     * INVALID_INPUT. Without it Telegram picks the color.
     */
    iconColor?: ForumTopicIconColor;
  }

  /** Kinds of members getSupergroupMembers returns. */
  export type SupergroupMembersFilterName =
    | "recent"
    | "contacts"
    | "administrators"
    | "search"
    | "restricted"
    | "banned"
    | "mention"
    | "bots";

  export interface GetSupergroupMembersOptions {
    /**
     * Defaults to "recent". "restricted" and "banned" need administrator
     * rights. An unknown name rejects INVALID_INPUT.
     */
    filter?: SupergroupMembersFilterName;
    /**
     * Search text for the contacts, search, restricted, banned and mention
     * filters; ignored by the others. Defaults to "".
     */
    query?: string;
    /** Number of members to skip. Defaults to 0. */
    offset?: number;
    /** 1 to 200, default 200. */
    limit?: number;
  }

  export interface GetMessageLinkOptions {
    /**
     * Start the linked video or audio at this second. Defaults to 0 (from
     * the start).
     */
    mediaTimestamp?: number;
    /** Link the whole media album. Defaults to false. */
    forAlbum?: boolean;
    /**
     * Link the message as a channel post comment, in a message thread or in
     * a forum topic. Defaults to false.
     */
    inMessageThread?: boolean;
  }

  export interface DownloadFileOptions {
    /**
     * 1 (lowest, default) to 32. Higher priority downloads go first. A value
     * outside 1..32 rejects INVALID_INPUT.
     */
    priority?: number;
    /**
     * true (default): resolve when the download has finished, failed or been
     * canceled. false: resolve at once with the file's current state;
     * progress arrives as updateFile on 'tdlib-update'.
     */
    synchronous?: boolean;
    /** Byte offset to start from. Defaults to 0. */
    offset?: number;
    /** Bytes to download from offset; 0 (default) for the whole file. */
    limit?: number;
  }

  // ==================== Result Types ====================

  /**
   * Most high-level methods return a WritableMap with a "raw" field
   * containing the full JSON response from TDLib.
   */
  export interface TdRawResult {
    raw: string;
  }

  /** Short names of the filters getChatMessagePosition accepts. */
  export type ChatMessagePositionFilterName =
    | "animation"
    | "audio"
    | "document"
    | "photo"
    | "poll"
    | "video"
    | "voiceNote"
    | "photoAndVideo"
    | "url"
    | "chatPhoto"
    | "videoNote"
    | "voiceAndVideoNote"
    | "mention"
    | "pinned";

  /**
   * A TDLib SearchMessagesFilter type name, such as
   * "searchMessagesFilterPhotoAndVideo", or its short form ("photoAndVideo").
   * TDLib does not accept searchMessagesFilterEmpty, UnreadMention,
   * UnreadReaction, UnreadPollVote or FailedToSend here.
   */
  export type ChatMessagePositionFilter =
    | ChatMessagePositionFilterName
    | `searchMessagesFilter${Capitalize<ChatMessagePositionFilterName>}`;

  export interface TdChatMessagePositionResult extends TdRawResult {
    count?: number;
  }

  export interface TdCancelDownloadByRemoteIdResult extends TdRawResult {
    tdFileId?: number;
    remoteFileId?: string;
    error?: string;
    message?: string;
  }

  export interface TdCloseChatResult {
    success: boolean;
  }

  export interface TdChatHistoryItem {
    raw_json: string;
  }

  /**
   * TDLib update event emitted via NativeEventEmitter.
   * Listen with: eventEmitter.addListener('tdlib-update', callback)
   */
  export interface TdLibUpdateEvent {
    type: string;
    raw: string;
  }

  // ==================== Base API ====================

  /**
   * Create a client without sending TDLib parameters (low-level mode).
   * Don't combine with startTdLib, which creates its own client.
   */
  export function td_json_client_create(): Promise<string>;
  /**
   * Fire-and-forget: resolves "Request sent successfully" once queued.
   * With startTdLib running, TDLib's response is not delivered; only the
   * updates the request causes arrive on 'tdlib-update'. Use invoke to get
   * the response. In low-level mode read responses with
   * td_json_client_receive.
   */
  export function td_json_client_send(request: Record<string, unknown>): Promise<string>;
  /**
   * Run a synchronous TDLib function. Needs a client (startTdLib or
   * td_json_client_create); getTextEntities does not. Rejects with the
   * TDLib code and message when TDLib returns an error.
   */
  export function td_json_client_execute(request: Record<string, unknown>): Promise<string>;
  /**
   * Low-level mode only: next response or update, waiting up to 10 s.
   * Rejects RECEIVE_LOOP_ACTIVE while startTdLib is running.
   */
  export function td_json_client_receive(): Promise<string>;
  /** Rejects with the TDLib code and message on a TDLib error. */
  export function getTextEntities(text: string): Promise<string>;
  /**
   * Call any TDLib function and wait for its result. `request` is the
   * function in TDLib JSON form, e.g. `{'@type': 'getChatFolder',
   * chat_folder_id: 1}`. Resolves with the result as a JSON string.
   * Rejects with the TDLib code and message on a TDLib error, INVALID_INPUT
   * when `request` is not an object or has no string "@type" (on Android
   * also for an unknown function or a field that does not fit the schema),
   * and CLIENT_NOT_INITIALIZED without a client. The library sets "@extra" itself; a caller's "@extra" is
   * ignored and the result has none. On iOS the 60 s request timeout
   * applies, except to a downloadFile with `synchronous: true`.
   */
  export function invoke(request: Record<string, unknown>): Promise<string>;

  // ==================== Options ====================

  export interface SetOptionValue {
    type: "string" | "integer" | "boolean" | "empty";
    value?: string | number | boolean;
  }

  /**
   * Get a TDLib option value by name.
   * Returns the value as a string ("true"/"false" for booleans, decimal
   * digits for integers), or null for empty options.
   */
  export function getOption(name: string): Promise<string | null>;

  /**
   * Set a TDLib option value.
   * @param name - Option name
   * @param value - Object with `type` and `value` fields
   */
  export function setOption(name: string, value: SetOptionValue): Promise<string>;

  /**
   * Search chats by query. Returns JSON array of chat objects.
   */
  export function searchChats(query: string, limit: number): Promise<string>;

  /**
   * Load chats from the server into TDLib's local cache.
   * Must be called before getChats to populate the chat list.
   */
  export function loadChats(limit: number): Promise<string>;

  /**
   * Get the list of chats. Returns JSON array of full chat objects.
   * Call loadChats first to ensure chats are loaded.
   */
  export function getChats(limit: number): Promise<string>;

  // ==================== Auth ====================

  /**
   * Start TDLib and send the parameters. Resolves "TDLib already started"
   * when a client is running and TDLib accepted its parameters. After a
   * failed call the next call starts a new client; during logout/destroy
   * it waits for the old client to close, then starts a new one.
   */
  export function startTdLib(parameters: TdLibParameters): Promise<string>;
  export function login(userDetails: UserDetails): Promise<string>;
  export function verifyPhoneNumber(otp: string): Promise<string>;
  export function verifyPassword(password: string): Promise<string>;
  export function getProfile(): Promise<string>;
  export function getAuthorizationState(): Promise<string>;
  export function logout(): Promise<string>;
  export function destroy(): Promise<string>;

  // ==================== Chat Operations ====================

  export function getChat(chatId: number): Promise<TdRawResult>;
  export function openChat(chatId: number): Promise<TdRawResult>;
  export function closeChat(chatId: number): Promise<TdCloseChatResult>;
  export function searchPublicChat(username: string): Promise<string>;
  export function joinChat(chatId: number): Promise<TdRawResult>;
  export function leaveChat(chatId: number): Promise<TdRawResult>;
  export function createPrivateChat(userId: number): Promise<string>;
  export function getChatMember(chatId: number, userId: number): Promise<TdRawResult>;
  export function getSupergroup(supergroupId: number): Promise<TdRawResult>;
  /**
   * Administrators of a basic group, supergroup or channel with their custom
   * titles. Resolves with the ChatAdministrators JSON.
   */
  export function getChatAdministrators(chatId: number): Promise<string>;
  /**
   * Members of a supergroup or channel. `supergroupId` is the supergroup id
   * (chat.type.supergroup_id), not the chat id, as for getSupergroup. Needs
   * supergroupFullInfo.can_get_members. Resolves with the ChatMembers JSON;
   * page with options.offset.
   */
  export function getSupergroupMembers(
    supergroupId: number,
    options?: GetSupergroupMembersOptions,
  ): Promise<string>;
  /**
   * Mute a chat for `muteForSeconds` seconds; 0 unmutes. TDLib treats more
   * than 366 days as forever. Reads the chat's current notification
   * settings with getChat and changes only the mute duration: a custom
   * sound, preview, story and mention settings stay as they were. Resolves
   * true. Rejects INVALID_INPUT unless `muteForSeconds` is a finite
   * number >= 0, and with the TDLib error code if getChat or
   * setChatNotificationSettings fails (for example an unknown chat).
   */
  export function muteChat(chatId: number, muteForSeconds: number): Promise<boolean>;

  // ==================== Message Operations ====================

  export function getMessage(chatId: number, messageId: number): Promise<TdRawResult>;
  export function getChatHistory(
    chatId: number,
    fromMessageId: number,
    limit: number,
    offset: number,
  ): Promise<TdChatHistoryItem[]>;
  export function sendMessage(
    chatId: number,
    text: string,
    replyToMessageId?: number,
  ): Promise<TdRawResult>;
  export function getMessagesCompat(chatId: number, messageIds: number[]): Promise<string>;
  export function viewMessages(
    chatId: number,
    messageIds: number[],
    forceRead: boolean,
  ): Promise<string>;
  /**
   * Approximate 1-based position of a message among the chat messages that
   * match `filter`; `count` holds it. `threadId` is a forum topic id, 0 for
   * the whole chat. Rejects INVALID_INPUT when `filter` is missing or one
   * TDLib does not support here.
   */
  export function getChatMessagePosition(
    chatId: number,
    messageId: number,
    threadId: number,
    filter: ChatMessagePositionFilter,
  ): Promise<TdChatMessagePositionResult>;
  export function getMessageThread(
    chatId: number,
    messageId: number,
  ): Promise<TdRawResult>;
  export function getMessageThreadHistory(
    chatId: number,
    messageThreadId: number,
    fromMessageId: number,
    offset: number,
    limit: number,
  ): Promise<TdRawResult>;
  export function deleteMessages(
    chatId: number,
    messageIds: number[],
    revoke?: boolean,
  ): Promise<boolean>;

  /**
   * Send a local photo file. `path` is a file path (on Android copy a
   * content:// URI to a file first). Resolves with the Message JSON; it is
   * still being sent, and the server id arrives in updateMessageSendSucceeded.
   * Rejects INVALID_INPUT when `path` is empty.
   */
  export function sendPhoto(
    chatId: number,
    path: string,
    options?: SendPhotoOptions,
  ): Promise<string>;
  /** Send a local video file. Same rules and result as sendPhoto. */
  export function sendVideo(
    chatId: number,
    path: string,
    options?: SendVideoOptions,
  ): Promise<string>;
  /** Send a local file as a document. Same rules and result as sendPhoto. */
  export function sendDocument(
    chatId: number,
    path: string,
    options?: SendDocumentOptions,
  ): Promise<string>;
  /**
   * Send a local voice note: Opus in a mono OGG container, or MP3 or M4A.
   * Same rules and result as sendPhoto.
   */
  export function sendVoiceNote(
    chatId: number,
    path: string,
    options?: SendVoiceNoteOptions,
  ): Promise<string>;
  /**
   * Send 2 to 10 local files as one album. Photos and videos can be mixed;
   * documents and audio can only be grouped with their own kind (TDLib
   * rejects other mixes with a TDLib error). Resolves with the Messages
   * JSON; like sendPhoto, the messages are still being sent. Rejects
   * INVALID_INPUT when `items` is not an array of 2 to 10 valid items.
   */
  export function sendMessageAlbum(
    chatId: number,
    items: AlbumItem[],
    options?: SendMessageAlbumOptions,
  ): Promise<string>;
  /**
   * Replace the text of a text message with plain, non-empty `text`.
   * Resolves with the edited Message JSON.
   */
  export function editMessageText(
    chatId: number,
    messageId: number,
    text: string,
  ): Promise<string>;
  /**
   * Replace the caption of a media message; "" removes it. Resolves with the
   * edited Message JSON.
   */
  export function editMessageCaption(
    chatId: number,
    messageId: number,
    caption: string,
  ): Promise<string>;
  /**
   * Forward messages from `fromChatId` to `chatId`. `messageIds` is a
   * non-empty array, at most 100, in increasing order. Resolves with the
   * Messages JSON; a message that could not be forwarded is null there.
   */
  export function forwardMessages(
    chatId: number,
    fromChatId: number,
    messageIds: number[],
    options?: ForwardMessagesOptions,
  ): Promise<string>;
  /** Pin a message. Resolves true. */
  export function pinChatMessage(
    chatId: number,
    messageId: number,
    options?: PinChatMessageOptions,
  ): Promise<boolean>;
  /** Unpin a message. Resolves true. */
  export function unpinChatMessage(chatId: number, messageId: number): Promise<boolean>;
  /**
   * Show an action such as "typing" to the chat. Telegram clears it after
   * about 5 s, so repeat it while the action lasts; "cancel" clears it now.
   * Resolves true. Rejects INVALID_INPUT for an unknown action.
   */
  export function sendChatAction(chatId: number, action: ChatActionName): Promise<boolean>;
  /**
   * Search one chat's messages, newest first. `query` may be "" to list the
   * messages that match `options.filter`. Needs the message database, which
   * startTdLib enables. Resolves with the FoundChatMessages JSON; page with
   * its next_from_message_id (0 at the end).
   */
  export function searchChatMessages(
    chatId: number,
    query: string,
    options?: SearchChatMessagesOptions,
  ): Promise<string>;

  /**
   * HTTPS link to a message in a supergroup or channel. Needs
   * messageProperties.can_get_link. Resolves with the MessageLink JSON
   * (`link`, `is_public`).
   */
  export function getMessageLink(
    chatId: number,
    messageId: number,
    options?: GetMessageLinkOptions,
  ): Promise<string>;
  /**
   * Resolve a t.me message link. Resolves with the MessageLinkInfo JSON
   * (`chat_id`, `message`, `media_timestamp`, `for_album`, ...). Rejects
   * INVALID_INPUT for an empty `url`.
   */
  export function getMessageLinkInfo(url: string): Promise<string>;

  // ==================== Forum Topics ====================

  /**
   * Topics of a forum supergroup. Resolves with the ForumTopics JSON; pass
   * its next_offset_date, next_offset_message_id and
   * next_offset_forum_topic_id to get the next page.
   */
  export function getForumTopics(
    chatId: number,
    options?: GetForumTopicsOptions,
  ): Promise<string>;
  /** Messages of one forum topic, newest first. Resolves with the Messages JSON. */
  export function getForumTopicHistory(
    chatId: number,
    forumTopicId: number,
    options?: GetForumTopicHistoryOptions,
  ): Promise<string>;
  /**
   * Create a forum topic. `name` is 1-128 characters. Needs the
   * can_manage_topics or can_create_topics right. Resolves with the
   * ForumTopicInfo JSON.
   */
  export function createForumTopic(
    chatId: number,
    name: string,
    options?: CreateForumTopicOptions,
  ): Promise<string>;

  // ==================== Comments ====================

  export function addComment(
    chatId: number,
    threadId: number,
    replyToMessageId: number,
    text: string,
  ): Promise<string>;
  /**
   * Posts a comment under a channel post (or a reply in a non-forum
   * supergroup thread). `chatId` and `messageThreadId` are the `chat_id`
   * and `message_thread_id` of the `messageThreadInfo` returned by
   * `getMessageThread(channelChatId, postMessageId)`: the chat is the
   * channel's linked discussion group, not the channel itself.
   */
  export function addChannelComment(
    chatId: number,
    messageThreadId: number,
    text: string,
    replyToMessageId?: number,
  ): Promise<string>;
  export function deleteComment(chatId: number, messageId: number): Promise<boolean>;

  // ==================== Reactions ====================

  export function addMessageReaction(
    chatId: number,
    messageId: number,
    emoji: string,
  ): Promise<string>;
  export function removeMessageReaction(
    chatId: number,
    messageId: number,
    emoji: string,
  ): Promise<string>;
  export function getAddedReactions(
    chatId: number,
    messageId: number,
  ): Promise<TdRawResult>;

  // ==================== User Operations ====================

  export function getUserProfile(userId: number): Promise<string>;
  /** JSON of TDLib userFullInfo (use getUserProfile for the user object). */
  export function getUserFull(userId: number): Promise<string>;
  export function getUserProfilePhotos(
    userId: number,
    offset: number,
    limit: number,
  ): Promise<string>;
  export function getUsersCompat(userIds: number[]): Promise<string>;

  // ==================== File Operations ====================

  /**
   * Download a file; `raw` is the File JSON. By default the download is
   * synchronous: it resolves when the whole file is local, with no timeout.
   * With `synchronous: false` it resolves as soon as TDLib started the
   * download, and progress arrives as updateFile on 'tdlib-update'.
   */
  export function downloadFile(
    fileId: number,
    options?: DownloadFileOptions,
  ): Promise<TdRawResult>;
  /** Synchronous download by remote id, no timeout. */
  export function downloadFileByRemoteId(remoteId: string): Promise<TdRawResult>;
  export function cancelDownloadFile(
    fileId: number,
    onlyIfPending: boolean,
  ): Promise<TdRawResult>;
  export function cancelDownloadByRemoteId(
    remoteId: string,
    onlyIfPending: boolean,
  ): Promise<TdCancelDownloadByRemoteIdResult>;
  export function getFile(fileId: number): Promise<TdRawResult>;

  // ==================== Events & Utilities ====================

  export function echoToJs(message: Record<string, unknown>): void;
  export function addListener(eventName: string): void;
  export function removeListeners(count: number): void;

  // ==================== Default Export ====================

  const TdLib: {
    td_json_client_create: typeof td_json_client_create;
    td_json_client_execute: typeof td_json_client_execute;
    td_json_client_send: typeof td_json_client_send;
    td_json_client_receive: typeof td_json_client_receive;
    getTextEntities: typeof getTextEntities;
    invoke: typeof invoke;

    startTdLib: typeof startTdLib;
    login: typeof login;
    verifyPhoneNumber: typeof verifyPhoneNumber;
    verifyPassword: typeof verifyPassword;
    getProfile: typeof getProfile;
    getAuthorizationState: typeof getAuthorizationState;
    logout: typeof logout;
    destroy: typeof destroy;

    getChat: typeof getChat;
    openChat: typeof openChat;
    closeChat: typeof closeChat;
    searchPublicChat: typeof searchPublicChat;
    joinChat: typeof joinChat;
    leaveChat: typeof leaveChat;
    createPrivateChat: typeof createPrivateChat;
    getChatMember: typeof getChatMember;
    getSupergroup: typeof getSupergroup;
    getChatAdministrators: typeof getChatAdministrators;
    getSupergroupMembers: typeof getSupergroupMembers;
    muteChat: typeof muteChat;

    getMessage: typeof getMessage;
    getChatHistory: typeof getChatHistory;
    sendMessage: typeof sendMessage;
    getMessagesCompat: typeof getMessagesCompat;
    viewMessages: typeof viewMessages;
    getChatMessagePosition: typeof getChatMessagePosition;
    getMessageThread: typeof getMessageThread;
    getMessageThreadHistory: typeof getMessageThreadHistory;
    deleteMessages: typeof deleteMessages;
    sendPhoto: typeof sendPhoto;
    sendVideo: typeof sendVideo;
    sendDocument: typeof sendDocument;
    sendVoiceNote: typeof sendVoiceNote;
    sendMessageAlbum: typeof sendMessageAlbum;
    editMessageText: typeof editMessageText;
    editMessageCaption: typeof editMessageCaption;
    forwardMessages: typeof forwardMessages;
    pinChatMessage: typeof pinChatMessage;
    unpinChatMessage: typeof unpinChatMessage;
    sendChatAction: typeof sendChatAction;
    searchChatMessages: typeof searchChatMessages;
    getMessageLink: typeof getMessageLink;
    getMessageLinkInfo: typeof getMessageLinkInfo;

    getForumTopics: typeof getForumTopics;
    getForumTopicHistory: typeof getForumTopicHistory;
    createForumTopic: typeof createForumTopic;

    addComment: typeof addComment;
    addChannelComment: typeof addChannelComment;
    deleteComment: typeof deleteComment;

    addMessageReaction: typeof addMessageReaction;
    removeMessageReaction: typeof removeMessageReaction;
    getAddedReactions: typeof getAddedReactions;

    getUserProfile: typeof getUserProfile;
    getUserFull: typeof getUserFull;
    getUserProfilePhotos: typeof getUserProfilePhotos;
    getUsersCompat: typeof getUsersCompat;

    downloadFile: typeof downloadFile;
    downloadFileByRemoteId: typeof downloadFileByRemoteId;
    cancelDownloadFile: typeof cancelDownloadFile;
    cancelDownloadByRemoteId: typeof cancelDownloadByRemoteId;
    getFile: typeof getFile;

    getOption: typeof getOption;
    setOption: typeof setOption;
    searchChats: typeof searchChats;
    loadChats: typeof loadChats;
    getChats: typeof getChats;

    echoToJs: typeof echoToJs;
    addListener: typeof addListener;
    removeListeners: typeof removeListeners;
  };

  export default TdLib;
}
