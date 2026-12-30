import { TurboModuleRegistry } from "react-native";

// TdLibModule is a TurboModule. Its spec, src/NativeTdLib.ts, is what codegen
// reads to build the native interfaces; this file only looks the module up.
const TdLibModule = TurboModuleRegistry.get("TdLibModule");

if (!TdLibModule) {
  throw new Error(
    "TdLibModule not found. react-native-tdlib 3 needs the New Architecture " +
      "(React Native 0.76 or newer with newArchEnabled). Make sure the " +
      "library is installed and the app was rebuilt.",
  );
}

const FILTER_PREFIX = "searchMessagesFilter";

// Accepts "searchMessagesFilterPhotoAndVideo" or the short "photoAndVideo".
// A missing filter becomes "", which native rejects with INVALID_INPUT.
function normalizeMessageFilter(filter) {
  if (typeof filter !== "string" || filter === "") return "";
  if (filter.startsWith(FILTER_PREFIX)) return filter;
  return FILTER_PREFIX + filter.charAt(0).toUpperCase() + filter.slice(1);
}

function isPlainObject(value) {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}

// Codegen throws synchronously on Android when a ReadableMap argument is not a
// plain object. Pass null instead, which native rejects with INVALID_INPUT.
function normalizeRequest(request) {
  return isPlainObject(request) ? request : null;
}

function invalidInput(message) {
  const error = new Error(message);
  error.code = "INVALID_INPUT";
  return Promise.reject(error);
}

// Options are optional, so a missing or null one becomes {}. Anything else
// that is not a plain object rejects here: codegen would throw synchronously
// on Android, and a dropped argument (a reply id or a caption passed where the
// options go) must not send silently.
function withOptions(options, call) {
  if (options === undefined || options === null) return call({});
  if (!isPlainObject(options)) return invalidInput("options must be an object");
  return call(options);
}

// Codegen throws synchronously when a ReadonlyArray argument is not an array.
// Pass [] instead, which native rejects with INVALID_INPUT (fewer than 2 items).
function normalizeItems(items) {
  return Array.isArray(items) ? items : [];
}

// Codegen throws synchronously when a number argument is not a number. Pass
// NaN instead, which native rejects with INVALID_INPUT.
function normalizeNumber(value) {
  return typeof value === "number" ? value : NaN;
}

// searchChatMessages takes the filter with or without the prefix, like
// getChatMessagePosition. The caller's object is not changed.
function normalizeSearchFilter(opts) {
  if (typeof opts.filter !== "string" || opts.filter === "") return opts;
  return { ...opts, filter: normalizeMessageFilter(opts.filter) };
}

export default {
  // Base API
  td_json_client_create: TdLibModule.td_json_client_create,
  td_json_client_execute: TdLibModule.td_json_client_execute,
  td_json_client_send: TdLibModule.td_json_client_send,
  td_json_client_receive: TdLibModule.td_json_client_receive,
  getTextEntities: TdLibModule.getTextEntities,
  invoke: (request) => TdLibModule.invoke(normalizeRequest(request)),

  // Auth
  startTdLib: TdLibModule.startTdLib,
  login: TdLibModule.login,
  verifyPhoneNumber: TdLibModule.verifyPhoneNumber,
  verifyPassword: TdLibModule.verifyPassword,
  getProfile: TdLibModule.getProfile,
  getAuthorizationState: TdLibModule.getAuthorizationState,
  logout: TdLibModule.logout,
  destroy: TdLibModule.destroy,

  // Chat Operations
  getChat: TdLibModule.getChat,
  openChat: TdLibModule.openChat,
  closeChat: TdLibModule.closeChat,
  searchPublicChat: TdLibModule.searchPublicChat,
  searchChats: TdLibModule.searchChats,
  joinChat: TdLibModule.joinChat,
  leaveChat: TdLibModule.leaveChat,
  createPrivateChat: TdLibModule.createPrivateChat,
  getChatMember: TdLibModule.getChatMember,
  getSupergroup: TdLibModule.getSupergroup,
  getChatAdministrators: TdLibModule.getChatAdministrators,
  getSupergroupMembers: (supergroupId, options) =>
    withOptions(options, (opts) =>
      TdLibModule.getSupergroupMembers(supergroupId, opts),
    ),
  muteChat: (chatId, muteForSeconds) =>
    TdLibModule.muteChat(chatId, normalizeNumber(muteForSeconds)),
  loadChats: TdLibModule.loadChats,
  getChats: TdLibModule.getChats,

  // Message Operations
  getMessage: TdLibModule.getMessage,
  getChatHistory: TdLibModule.getChatHistory,
  sendMessage: (chatId, text, replyToMessageId) =>
    TdLibModule.sendMessage(chatId, text, replyToMessageId ?? 0),
  getMessagesCompat: TdLibModule.getMessagesCompat,
  viewMessages: TdLibModule.viewMessages,
  getChatMessagePosition: (chatId, messageId, threadId, filter) =>
    TdLibModule.getChatMessagePosition(
      chatId,
      messageId,
      threadId,
      normalizeMessageFilter(filter),
    ),
  getMessageThread: TdLibModule.getMessageThread,
  getMessageThreadHistory: TdLibModule.getMessageThreadHistory,
  deleteMessages: (chatId, messageIds, revoke = true) =>
    TdLibModule.deleteMessages(chatId, messageIds, revoke),
  sendPhoto: (chatId, path, options) =>
    withOptions(options, (opts) => TdLibModule.sendPhoto(chatId, path, opts)),
  sendVideo: (chatId, path, options) =>
    withOptions(options, (opts) => TdLibModule.sendVideo(chatId, path, opts)),
  sendDocument: (chatId, path, options) =>
    withOptions(options, (opts) =>
      TdLibModule.sendDocument(chatId, path, opts),
    ),
  sendVoiceNote: (chatId, path, options) =>
    withOptions(options, (opts) =>
      TdLibModule.sendVoiceNote(chatId, path, opts),
    ),
  sendMessageAlbum: (chatId, items, options) =>
    withOptions(options, (opts) =>
      TdLibModule.sendMessageAlbum(chatId, normalizeItems(items), opts),
    ),
  editMessageText: TdLibModule.editMessageText,
  editMessageCaption: TdLibModule.editMessageCaption,
  forwardMessages: (chatId, fromChatId, messageIds, options) =>
    withOptions(options, (opts) =>
      TdLibModule.forwardMessages(chatId, fromChatId, messageIds, opts),
    ),
  pinChatMessage: (chatId, messageId, options) =>
    withOptions(options, (opts) =>
      TdLibModule.pinChatMessage(chatId, messageId, opts),
    ),
  unpinChatMessage: TdLibModule.unpinChatMessage,
  sendChatAction: TdLibModule.sendChatAction,
  searchChatMessages: (chatId, query, options) =>
    withOptions(options, (opts) =>
      TdLibModule.searchChatMessages(chatId, query, normalizeSearchFilter(opts)),
    ),
  getMessageLink: (chatId, messageId, options) =>
    withOptions(options, (opts) =>
      TdLibModule.getMessageLink(chatId, messageId, opts),
    ),
  // A non-string url would make codegen throw synchronously on Android;
  // "" rejects INVALID_INPUT natively.
  getMessageLinkInfo: (url) =>
    TdLibModule.getMessageLinkInfo(typeof url === "string" ? url : ""),

  // Forum topics
  getForumTopics: (chatId, options) =>
    withOptions(options, (opts) => TdLibModule.getForumTopics(chatId, opts)),
  getForumTopicHistory: (chatId, forumTopicId, options) =>
    withOptions(options, (opts) =>
      TdLibModule.getForumTopicHistory(chatId, forumTopicId, opts),
    ),
  createForumTopic: (chatId, name, options) =>
    withOptions(options, (opts) =>
      TdLibModule.createForumTopic(chatId, name, opts),
    ),

  // Comments
  addComment: TdLibModule.addComment,
  addChannelComment: (chatId, messageThreadId, text, replyToMessageId) =>
    TdLibModule.addChannelComment(
      chatId,
      messageThreadId,
      replyToMessageId ?? 0,
      text,
    ),
  deleteComment: TdLibModule.deleteComment,

  // Reactions
  addMessageReaction: TdLibModule.addMessageReaction,
  removeMessageReaction: TdLibModule.removeMessageReaction,
  getAddedReactions: TdLibModule.getAddedReactions,

  // User Operations
  getUserProfile: TdLibModule.getUserProfile,
  getUserFull: TdLibModule.getUserFull,
  getUserProfilePhotos: TdLibModule.getUserProfilePhotos,
  getUsersCompat: TdLibModule.getUsersCompat,

  // File Operations
  downloadFile: (fileId, options) =>
    withOptions(options, (opts) => TdLibModule.downloadFile(fileId, opts)),
  downloadFileByRemoteId: TdLibModule.downloadFileByRemoteId,
  cancelDownloadFile: TdLibModule.cancelDownloadFile,
  cancelDownloadByRemoteId: TdLibModule.cancelDownloadByRemoteId,
  getFile: TdLibModule.getFile,

  // Options
  getOption: TdLibModule.getOption,
  setOption: TdLibModule.setOption,

  // Events & Utilities
  echoToJs: TdLibModule.echoToJs,
  addListener: TdLibModule.addListener,
  removeListeners: TdLibModule.removeListeners,
};
