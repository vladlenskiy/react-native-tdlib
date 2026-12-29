/**
 * Errors: every method rejects with a string `code` and a `message`.
 * A TDLib error rejects with TDLib's numeric error code as a string
 * (e.g. "400") and TDLib's message; it never resolves as success.
 * Local failures use CLIENT_NOT_INITIALIZED, INVALID_INPUT and
 * MODULE_INVALIDATED. These codes are the same on iOS and Android; a few
 * others are platform-specific (iOS CLIENT_CLOSED and TDLIB_TIMEOUT, see
 * docs/api-reference.md#errors).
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

  /** Synchronous download: resolves when the whole file is local, no timeout. */
  export function downloadFile(fileId: number): Promise<TdRawResult>;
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

    getMessage: typeof getMessage;
    getChatHistory: typeof getChatHistory;
    sendMessage: typeof sendMessage;
    getMessagesCompat: typeof getMessagesCompat;
    viewMessages: typeof viewMessages;
    getChatMessagePosition: typeof getChatMessagePosition;
    getMessageThread: typeof getMessageThread;
    getMessageThreadHistory: typeof getMessageThreadHistory;
    deleteMessages: typeof deleteMessages;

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
