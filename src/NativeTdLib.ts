import type {TurboModule} from 'react-native';
import {TurboModuleRegistry} from 'react-native';
import type {Int32, UnsafeObject} from 'react-native/Libraries/Types/CodegenTypes';

export interface Spec extends TurboModule {
  // Base API
  td_json_client_create(): Promise<UnsafeObject>;
  td_json_client_execute(request: UnsafeObject): Promise<UnsafeObject>;
  td_json_client_send(request: UnsafeObject): Promise<UnsafeObject>;
  td_json_client_receive(): Promise<UnsafeObject>;
  getTextEntities(text: string): Promise<UnsafeObject>;
  invoke(request: UnsafeObject): Promise<UnsafeObject>;

  // Auth
  startTdLib(parameters: UnsafeObject): Promise<UnsafeObject>;
  login(userDetails: UnsafeObject): Promise<UnsafeObject>;
  verifyPhoneNumber(code: string): Promise<UnsafeObject>;
  verifyPassword(password: string): Promise<UnsafeObject>;
  getProfile(): Promise<UnsafeObject>;
  getAuthorizationState(): Promise<UnsafeObject>;
  logout(): Promise<UnsafeObject>;
  destroy(): Promise<UnsafeObject>;

  // Chats
  getChat(chatId: number): Promise<UnsafeObject>;
  openChat(chatId: number): Promise<UnsafeObject>;
  closeChat(chatId: number): Promise<UnsafeObject>;
  searchPublicChat(username: string): Promise<UnsafeObject>;
  searchChats(query: string, limit: Int32): Promise<UnsafeObject>;
  joinChat(chatId: number): Promise<UnsafeObject>;
  leaveChat(chatId: number): Promise<UnsafeObject>;
  createPrivateChat(userId: number): Promise<UnsafeObject>;
  getChatMember(chatId: number, userId: number): Promise<UnsafeObject>;
  getSupergroup(supergroupId: number): Promise<UnsafeObject>;
  getChatAdministrators(chatId: number): Promise<UnsafeObject>;
  getSupergroupMembers(
    supergroupId: number,
    options: UnsafeObject,
  ): Promise<UnsafeObject>;
  muteChat(chatId: number, muteForSeconds: number): Promise<UnsafeObject>;
  loadChats(limit: Int32): Promise<UnsafeObject>;
  getChats(limit: Int32): Promise<UnsafeObject>;

  // Messages
  getMessage(chatId: number, messageId: number): Promise<UnsafeObject>;
  getChatHistory(
    chatId: number,
    fromMessageId: number,
    limit: Int32,
    offset: Int32,
  ): Promise<UnsafeObject>;
  sendMessage(
    chatId: number,
    text: string,
    replyToMessageId: number,
  ): Promise<UnsafeObject>;
  getMessagesCompat(
    chatId: number,
    messageIds: ReadonlyArray<number>,
  ): Promise<UnsafeObject>;
  viewMessages(
    chatId: number,
    messageIds: ReadonlyArray<number>,
    forceRead: boolean,
  ): Promise<UnsafeObject>;
  getChatMessagePosition(
    chatId: number,
    messageId: number,
    threadId: number,
    filter: string,
  ): Promise<UnsafeObject>;
  getMessageThread(chatId: number, messageId: number): Promise<UnsafeObject>;
  getMessageThreadHistory(
    chatId: number,
    messageThreadId: number,
    fromMessageId: number,
    offset: Int32,
    limit: Int32,
  ): Promise<UnsafeObject>;
  deleteMessages(
    chatId: number,
    messageIds: ReadonlyArray<number>,
    revoke: boolean,
  ): Promise<UnsafeObject>;
  sendPhoto(
    chatId: number,
    path: string,
    options: UnsafeObject,
  ): Promise<UnsafeObject>;
  sendVideo(
    chatId: number,
    path: string,
    options: UnsafeObject,
  ): Promise<UnsafeObject>;
  sendDocument(
    chatId: number,
    path: string,
    options: UnsafeObject,
  ): Promise<UnsafeObject>;
  sendVoiceNote(
    chatId: number,
    path: string,
    options: UnsafeObject,
  ): Promise<UnsafeObject>;
  sendMessageAlbum(
    chatId: number,
    items: ReadonlyArray<UnsafeObject>,
    options: UnsafeObject,
  ): Promise<UnsafeObject>;
  editMessageText(
    chatId: number,
    messageId: number,
    text: string,
  ): Promise<UnsafeObject>;
  editMessageCaption(
    chatId: number,
    messageId: number,
    caption: string,
  ): Promise<UnsafeObject>;
  forwardMessages(
    chatId: number,
    fromChatId: number,
    messageIds: ReadonlyArray<number>,
    options: UnsafeObject,
  ): Promise<UnsafeObject>;
  pinChatMessage(
    chatId: number,
    messageId: number,
    options: UnsafeObject,
  ): Promise<UnsafeObject>;
  unpinChatMessage(chatId: number, messageId: number): Promise<UnsafeObject>;
  sendChatAction(chatId: number, action: string): Promise<UnsafeObject>;
  searchChatMessages(
    chatId: number,
    query: string,
    options: UnsafeObject,
  ): Promise<UnsafeObject>;
  getMessageLink(
    chatId: number,
    messageId: number,
    options: UnsafeObject,
  ): Promise<UnsafeObject>;
  getMessageLinkInfo(url: string): Promise<UnsafeObject>;

  // Forum topics
  getForumTopics(chatId: number, options: UnsafeObject): Promise<UnsafeObject>;
  getForumTopicHistory(
    chatId: number,
    forumTopicId: number,
    options: UnsafeObject,
  ): Promise<UnsafeObject>;
  createForumTopic(
    chatId: number,
    name: string,
    options: UnsafeObject,
  ): Promise<UnsafeObject>;

  // Comments
  addComment(
    chatId: number,
    threadId: number,
    replyToMessageId: number,
    text: string,
  ): Promise<UnsafeObject>;
  addChannelComment(
    chatId: number,
    messageThreadId: number,
    replyToMessageId: number,
    text: string,
  ): Promise<UnsafeObject>;
  deleteComment(chatId: number, messageId: number): Promise<UnsafeObject>;

  // Reactions
  addMessageReaction(
    chatId: number,
    messageId: number,
    emoji: string,
  ): Promise<UnsafeObject>;
  removeMessageReaction(
    chatId: number,
    messageId: number,
    emoji: string,
  ): Promise<UnsafeObject>;
  getAddedReactions(chatId: number, messageId: number): Promise<UnsafeObject>;

  // Users
  getUserProfile(userId: number): Promise<UnsafeObject>;
  getUserFull(userId: number): Promise<UnsafeObject>;
  getUserProfilePhotos(
    userId: number,
    offset: Int32,
    limit: Int32,
  ): Promise<UnsafeObject>;
  getUsersCompat(userIds: ReadonlyArray<number>): Promise<UnsafeObject>;

  // Files
  downloadFile(fileId: Int32, options: UnsafeObject): Promise<UnsafeObject>;
  downloadFileByRemoteId(remoteId: string): Promise<UnsafeObject>;
  cancelDownloadFile(fileId: Int32, onlyIfPending: boolean): Promise<UnsafeObject>;
  cancelDownloadByRemoteId(
    remoteFileId: string,
    onlyIfPending: boolean,
  ): Promise<UnsafeObject>;
  getFile(fileId: Int32): Promise<UnsafeObject>;

  // Options
  getOption(name: string): Promise<UnsafeObject>;
  setOption(name: string, value: UnsafeObject): Promise<UnsafeObject>;

  // Events and utilities
  echoToJs(message: UnsafeObject): void;
  addListener(eventName: string): void;
  removeListeners(count: number): void;
}

export default TurboModuleRegistry.getEnforcing<Spec>('TdLibModule');
