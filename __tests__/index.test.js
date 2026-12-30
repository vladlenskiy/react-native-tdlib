// Mock react-native TurboModuleRegistry before importing
const mockMethods = {
  td_json_client_create: jest.fn(),
  td_json_client_execute: jest.fn(),
  td_json_client_send: jest.fn(),
  td_json_client_receive: jest.fn(),
  getTextEntities: jest.fn(),
  invoke: jest.fn(),
  startTdLib: jest.fn(),
  login: jest.fn(),
  verifyPhoneNumber: jest.fn(),
  verifyPassword: jest.fn(),
  getProfile: jest.fn(),
  getAuthorizationState: jest.fn(),
  logout: jest.fn(),
  destroy: jest.fn(),
  getChat: jest.fn(),
  openChat: jest.fn(),
  closeChat: jest.fn(),
  searchPublicChat: jest.fn(),
  searchChats: jest.fn(),
  joinChat: jest.fn(),
  leaveChat: jest.fn(),
  createPrivateChat: jest.fn(),
  getChatMember: jest.fn(),
  getSupergroup: jest.fn(),
  getChatAdministrators: jest.fn(),
  getSupergroupMembers: jest.fn(),
  muteChat: jest.fn(),
  loadChats: jest.fn(),
  getChats: jest.fn(),
  getMessage: jest.fn(),
  getChatHistory: jest.fn(),
  sendMessage: jest.fn(),
  getMessagesCompat: jest.fn(),
  viewMessages: jest.fn(),
  getChatMessagePosition: jest.fn(),
  getMessageThread: jest.fn(),
  getMessageThreadHistory: jest.fn(),
  deleteMessages: jest.fn(),
  sendPhoto: jest.fn(),
  sendVideo: jest.fn(),
  sendDocument: jest.fn(),
  sendVoiceNote: jest.fn(),
  sendMessageAlbum: jest.fn(),
  editMessageText: jest.fn(),
  editMessageCaption: jest.fn(),
  forwardMessages: jest.fn(),
  pinChatMessage: jest.fn(),
  unpinChatMessage: jest.fn(),
  sendChatAction: jest.fn(),
  searchChatMessages: jest.fn(),
  getMessageLink: jest.fn(),
  getMessageLinkInfo: jest.fn(),
  getForumTopics: jest.fn(),
  getForumTopicHistory: jest.fn(),
  createForumTopic: jest.fn(),
  addComment: jest.fn(),
  addChannelComment: jest.fn(),
  deleteComment: jest.fn(),
  addMessageReaction: jest.fn(),
  removeMessageReaction: jest.fn(),
  getAddedReactions: jest.fn(),
  getUserProfile: jest.fn(),
  getUserFull: jest.fn(),
  getUserProfilePhotos: jest.fn(),
  getUsersCompat: jest.fn(),
  downloadFile: jest.fn(),
  downloadFileByRemoteId: jest.fn(),
  cancelDownloadFile: jest.fn(),
  cancelDownloadByRemoteId: jest.fn(),
  getFile: jest.fn(),
  getOption: jest.fn(),
  setOption: jest.fn(),
  echoToJs: jest.fn(),
  addListener: jest.fn(),
  removeListeners: jest.fn(),
};

jest.mock('react-native', () => ({
  TurboModuleRegistry: {
    get: (name) => (name === 'TdLibModule' ? mockMethods : null),
  },
}));

const TdLib = require('../index').default;

describe('react-native-tdlib', () => {
  describe('module export', () => {
    it('exports a default object', () => {
      expect(TdLib).toBeDefined();
      expect(typeof TdLib).toBe('object');
    });

    it('exports all expected methods', () => {
      const expectedMethods = Object.keys(mockMethods);
      for (const method of expectedMethods) {
        expect(TdLib).toHaveProperty(method);
        expect(typeof TdLib[method]).toBe('function');
      }
    });

    it('does not export extra unexpected methods', () => {
      const exportedKeys = Object.keys(TdLib);
      const expectedKeys = Object.keys(mockMethods);
      expect(exportedKeys.sort()).toEqual(expectedKeys.sort());
    });
  });

  describe('method count', () => {
    it('exports exactly 75 methods', () => {
      expect(Object.keys(TdLib)).toHaveLength(75);
    });
  });

  describe('Base API methods', () => {
    it('delegates td_json_client_create to native module', () => {
      TdLib.td_json_client_create();
      expect(mockMethods.td_json_client_create).toHaveBeenCalled();
    });

    it('delegates td_json_client_send to native module', () => {
      const request = { '@type': 'getChat', chat_id: 123 };
      TdLib.td_json_client_send(request);
      expect(mockMethods.td_json_client_send).toHaveBeenCalledWith(request);
    });

    it('delegates td_json_client_execute to native module', () => {
      const request = { '@type': 'setLogVerbosityLevel', new_verbosity_level: 0 };
      TdLib.td_json_client_execute(request);
      expect(mockMethods.td_json_client_execute).toHaveBeenCalledWith(request);
    });

    it('delegates td_json_client_receive to native module', () => {
      TdLib.td_json_client_receive();
      expect(mockMethods.td_json_client_receive).toHaveBeenCalled();
    });

    it('delegates getTextEntities to native module', () => {
      TdLib.getTextEntities('@telegram #test');
      expect(mockMethods.getTextEntities).toHaveBeenCalledWith('@telegram #test');
    });

    it('delegates invoke with the request object', () => {
      const request = { '@type': 'getChatFolder', chat_folder_id: 1 };
      TdLib.invoke(request);
      expect(mockMethods.invoke).toHaveBeenCalledWith(request);
    });

    it('passes null to native invoke when the request is not a plain object', () => {
      for (const request of ['getMe', 42, true, [], undefined, null, () => {}]) {
        TdLib.invoke(request);
        expect(mockMethods.invoke).toHaveBeenLastCalledWith(null);
      }
    });

    it('returns the native invoke promise', async () => {
      mockMethods.invoke.mockResolvedValueOnce('{"@type":"optionValueString","value":"1.8.71"}');
      await expect(TdLib.invoke({ '@type': 'getOption', name: 'version' })).resolves.toBe(
        '{"@type":"optionValueString","value":"1.8.71"}',
      );
    });
  });

  describe('High-level API methods', () => {
    it('delegates startTdLib with parameters', () => {
      const params = { api_id: 12345, api_hash: 'test_hash' };
      TdLib.startTdLib(params);
      expect(mockMethods.startTdLib).toHaveBeenCalledWith(params);
    });

    it('passes the optional storage parameters of startTdLib through unchanged', () => {
      const params = {
        api_id: 12345,
        api_hash: 'test_hash',
        database_directory: '/data/tdlib',
        files_directory: '/data/tdlib-files',
        database_encryption_key: 'c2VjcmV0LWtleQ==',
        use_file_database: true,
        use_chat_info_database: true,
        use_message_database: false,
        use_secret_chats: false,
      };
      TdLib.startTdLib(params);
      expect(mockMethods.startTdLib).toHaveBeenLastCalledWith(params);
      expect(mockMethods.startTdLib.mock.lastCall[0]).toBe(params);
    });

    it('delegates login with user details', () => {
      const details = { countrycode: '+1', phoneNumber: '1234567890' };
      TdLib.login(details);
      expect(mockMethods.login).toHaveBeenCalledWith(details);
    });

    it('delegates getChat with chatId', () => {
      TdLib.getChat(12345);
      expect(mockMethods.getChat).toHaveBeenCalledWith(12345);
    });

    it('delegates sendMessage with chatId and text', () => {
      TdLib.sendMessage(12345, 'Hello');
      expect(mockMethods.sendMessage).toHaveBeenCalledWith(12345, 'Hello', 0);
    });

    it('delegates sendMessage with replyToMessageId', () => {
      TdLib.sendMessage(12345, 'Hi', 555);
      expect(mockMethods.sendMessage).toHaveBeenCalledWith(12345, 'Hi', 555);
    });

    it('delegates getOption with name', () => {
      TdLib.getOption('version');
      expect(mockMethods.getOption).toHaveBeenCalledWith('version');
    });

    it('delegates setOption with name and value', () => {
      const value = { type: 'boolean', value: true };
      TdLib.setOption('online', value);
      expect(mockMethods.setOption).toHaveBeenCalledWith('online', value);
    });

    it('delegates loadChats with limit', () => {
      TdLib.loadChats(20);
      expect(mockMethods.loadChats).toHaveBeenCalledWith(20);
    });

    it('delegates getChats with limit', () => {
      TdLib.getChats(20);
      expect(mockMethods.getChats).toHaveBeenCalledWith(20);
    });

    it('delegates deleteMessages with default revoke=true', () => {
      TdLib.deleteMessages(12345, [111, 222]);
      expect(mockMethods.deleteMessages).toHaveBeenCalledWith(12345, [111, 222], true);
    });

    it('delegates deleteMessages with explicit revoke flag', () => {
      TdLib.deleteMessages(12345, [111], false);
      expect(mockMethods.deleteMessages).toHaveBeenCalledWith(12345, [111], false);
    });

    it('passes a full getChatMessagePosition filter name through', () => {
      TdLib.getChatMessagePosition(12345, 678, 0, 'searchMessagesFilterPhotoAndVideo');
      expect(mockMethods.getChatMessagePosition).toHaveBeenLastCalledWith(
        12345,
        678,
        0,
        'searchMessagesFilterPhotoAndVideo',
      );
    });

    it('adds the searchMessagesFilter prefix to a short filter name', () => {
      TdLib.getChatMessagePosition(12345, 678, 7, 'photoAndVideo');
      expect(mockMethods.getChatMessagePosition).toHaveBeenLastCalledWith(
        12345,
        678,
        7,
        'searchMessagesFilterPhotoAndVideo',
      );
      TdLib.getChatMessagePosition(12345, 678, 0, 'url');
      expect(mockMethods.getChatMessagePosition).toHaveBeenLastCalledWith(
        12345,
        678,
        0,
        'searchMessagesFilterUrl',
      );
    });

    it('passes an empty getChatMessagePosition filter when none is given', () => {
      TdLib.getChatMessagePosition(12345, 678, 0);
      expect(mockMethods.getChatMessagePosition).toHaveBeenLastCalledWith(12345, 678, 0, '');
      TdLib.getChatMessagePosition(12345, 678, 0, null);
      expect(mockMethods.getChatMessagePosition).toHaveBeenLastCalledWith(12345, 678, 0, '');
      TdLib.getChatMessagePosition(12345, 678, 0, '');
      expect(mockMethods.getChatMessagePosition).toHaveBeenLastCalledWith(12345, 678, 0, '');
    });

    it('delegates addChannelComment with replyToMessageId defaulting to 0', () => {
      TdLib.addChannelComment(-1001234567890, 4294967296, 'Nice post');
      expect(mockMethods.addChannelComment).toHaveBeenCalledWith(
        -1001234567890,
        4294967296,
        0,
        'Nice post',
      );
    });

    it('delegates addChannelComment with replyToMessageId', () => {
      TdLib.addChannelComment(-1001234567890, 4294967296, 'Agreed', 777);
      expect(mockMethods.addChannelComment).toHaveBeenCalledWith(
        -1001234567890,
        4294967296,
        777,
        'Agreed',
      );
    });
  });
});

describe('messaging methods', () => {
  const CHAT = -1001234567890;

  describe.each(['sendPhoto', 'sendVideo', 'sendDocument', 'sendVoiceNote'])(
    '%s',
    (method) => {
      it('passes an empty options object when none is given', () => {
        TdLib[method](CHAT, '/tmp/file.bin');
        expect(mockMethods[method]).toHaveBeenLastCalledWith(CHAT, '/tmp/file.bin', {});
      });

      it('passes the options through', () => {
        const options = { caption: 'Hi', replyToMessageId: 42 };
        TdLib[method](CHAT, '/tmp/file.bin', options);
        expect(mockMethods[method]).toHaveBeenLastCalledWith(CHAT, '/tmp/file.bin', options);
      });

      it('passes an empty options object for null', () => {
        TdLib[method](CHAT, '/tmp/file.bin', null);
        expect(mockMethods[method]).toHaveBeenLastCalledWith(CHAT, '/tmp/file.bin', {});
      });

      it('rejects INVALID_INPUT for options that are not a plain object', async () => {
        mockMethods[method].mockClear();
        for (const options of ['caption', 5, [], true]) {
          await expect(TdLib[method](CHAT, '/tmp/file.bin', options)).rejects.toMatchObject({
            code: 'INVALID_INPUT',
            message: 'options must be an object',
          });
        }
        expect(mockMethods[method]).not.toHaveBeenCalled();
      });

      it('returns the native promise', async () => {
        mockMethods[method].mockResolvedValueOnce('{"@type":"message","id":1}');
        await expect(TdLib[method](CHAT, '/tmp/file.bin')).resolves.toBe(
          '{"@type":"message","id":1}',
        );
      });
    },
  );

  it('passes every sendPhoto option through unchanged', () => {
    const options = { caption: 'c', replyToMessageId: 7, width: 640, height: 480, hasSpoiler: true };
    TdLib.sendPhoto(CHAT, '/p.jpg', options);
    expect(mockMethods.sendPhoto).toHaveBeenLastCalledWith(CHAT, '/p.jpg', options);
  });

  it('passes every sendVideo option through unchanged', () => {
    const options = {
      caption: 'c',
      replyToMessageId: 7,
      duration: 12,
      width: 1280,
      height: 720,
      supportsStreaming: true,
      hasSpoiler: false,
    };
    TdLib.sendVideo(CHAT, '/v.mp4', options);
    expect(mockMethods.sendVideo).toHaveBeenLastCalledWith(CHAT, '/v.mp4', options);
  });

  it('passes sendDocument disableContentTypeDetection through', () => {
    TdLib.sendDocument(CHAT, '/d.pdf', { disableContentTypeDetection: true });
    expect(mockMethods.sendDocument).toHaveBeenLastCalledWith(CHAT, '/d.pdf', {
      disableContentTypeDetection: true,
    });
  });

  it('passes sendVoiceNote duration through', () => {
    TdLib.sendVoiceNote(CHAT, '/n.ogg', { duration: 3 });
    expect(mockMethods.sendVoiceNote).toHaveBeenLastCalledWith(CHAT, '/n.ogg', { duration: 3 });
  });

  it('delegates editMessageText', () => {
    TdLib.editMessageText(CHAT, 55, 'Edited');
    expect(mockMethods.editMessageText).toHaveBeenLastCalledWith(CHAT, 55, 'Edited');
  });

  it('delegates editMessageCaption, including an empty caption', () => {
    TdLib.editMessageCaption(CHAT, 55, 'New caption');
    expect(mockMethods.editMessageCaption).toHaveBeenLastCalledWith(CHAT, 55, 'New caption');
    TdLib.editMessageCaption(CHAT, 55, '');
    expect(mockMethods.editMessageCaption).toHaveBeenLastCalledWith(CHAT, 55, '');
  });

  it('delegates forwardMessages with an empty options object by default', () => {
    TdLib.forwardMessages(CHAT, 777, [1, 2, 3]);
    expect(mockMethods.forwardMessages).toHaveBeenLastCalledWith(CHAT, 777, [1, 2, 3], {});
  });

  it('delegates forwardMessages with options', () => {
    TdLib.forwardMessages(CHAT, 777, [5], { sendCopy: true, removeCaption: true });
    expect(mockMethods.forwardMessages).toHaveBeenLastCalledWith(CHAT, 777, [5], {
      sendCopy: true,
      removeCaption: true,
    });
  });

  it('delegates pinChatMessage with an empty options object by default', () => {
    TdLib.pinChatMessage(CHAT, 55);
    expect(mockMethods.pinChatMessage).toHaveBeenLastCalledWith(CHAT, 55, {});
  });

  it('delegates pinChatMessage with options', () => {
    TdLib.pinChatMessage(CHAT, 55, { disableNotification: true, onlyForSelf: false });
    expect(mockMethods.pinChatMessage).toHaveBeenLastCalledWith(CHAT, 55, {
      disableNotification: true,
      onlyForSelf: false,
    });
  });

  it('delegates unpinChatMessage', () => {
    TdLib.unpinChatMessage(CHAT, 55);
    expect(mockMethods.unpinChatMessage).toHaveBeenLastCalledWith(CHAT, 55);
  });

  it('delegates sendChatAction with the action name', () => {
    TdLib.sendChatAction(CHAT, 'typing');
    expect(mockMethods.sendChatAction).toHaveBeenLastCalledWith(CHAT, 'typing');
    TdLib.sendChatAction(CHAT, 'cancel');
    expect(mockMethods.sendChatAction).toHaveBeenLastCalledWith(CHAT, 'cancel');
  });

  describe('searchChatMessages', () => {
    it('passes an empty options object when none is given', () => {
      TdLib.searchChatMessages(CHAT, 'invoice');
      expect(mockMethods.searchChatMessages).toHaveBeenLastCalledWith(CHAT, 'invoice', {});
    });

    it('passes paging options through', () => {
      const options = { fromMessageId: 99, offset: -5, limit: 20 };
      TdLib.searchChatMessages(CHAT, '', options);
      expect(mockMethods.searchChatMessages).toHaveBeenLastCalledWith(CHAT, '', options);
    });

    it('adds the searchMessagesFilter prefix to a short filter name', () => {
      TdLib.searchChatMessages(CHAT, '', { filter: 'photoAndVideo', limit: 10 });
      expect(mockMethods.searchChatMessages).toHaveBeenLastCalledWith(CHAT, '', {
        filter: 'searchMessagesFilterPhotoAndVideo',
        limit: 10,
      });
    });

    it('keeps a full filter name', () => {
      TdLib.searchChatMessages(CHAT, 'x', { filter: 'searchMessagesFilterDocument' });
      expect(mockMethods.searchChatMessages).toHaveBeenLastCalledWith(CHAT, 'x', {
        filter: 'searchMessagesFilterDocument',
      });
    });

    it('leaves a missing or empty filter alone', () => {
      TdLib.searchChatMessages(CHAT, 'x', { filter: '' });
      expect(mockMethods.searchChatMessages).toHaveBeenLastCalledWith(CHAT, 'x', { filter: '' });
      TdLib.searchChatMessages(CHAT, 'x', { limit: 5 });
      expect(mockMethods.searchChatMessages).toHaveBeenLastCalledWith(CHAT, 'x', { limit: 5 });
    });

    it('does not change the caller options object', () => {
      const options = { filter: 'url' };
      TdLib.searchChatMessages(CHAT, '', options);
      expect(options).toEqual({ filter: 'url' });
    });
  });

  describe('forum topics', () => {
    it('delegates getForumTopics with an empty options object by default', () => {
      TdLib.getForumTopics(CHAT);
      expect(mockMethods.getForumTopics).toHaveBeenLastCalledWith(CHAT, {});
    });

    it('delegates getForumTopics with paging options', () => {
      const options = {
        query: 'news',
        limit: 20,
        offsetDate: 1700000000,
        offsetMessageId: 12345,
        offsetForumTopicId: 9,
      };
      TdLib.getForumTopics(CHAT, options);
      expect(mockMethods.getForumTopics).toHaveBeenLastCalledWith(CHAT, options);
    });

    it('delegates getForumTopicHistory with an empty options object by default', () => {
      TdLib.getForumTopicHistory(CHAT, 3);
      expect(mockMethods.getForumTopicHistory).toHaveBeenLastCalledWith(CHAT, 3, {});
    });

    it('delegates getForumTopicHistory with options', () => {
      const options = { fromMessageId: 100, offset: -2, limit: 10 };
      TdLib.getForumTopicHistory(CHAT, 3, options);
      expect(mockMethods.getForumTopicHistory).toHaveBeenLastCalledWith(CHAT, 3, options);
    });

    it('delegates createForumTopic with an empty options object by default', () => {
      TdLib.createForumTopic(CHAT, 'Releases');
      expect(mockMethods.createForumTopic).toHaveBeenLastCalledWith(CHAT, 'Releases', {});
    });

    it('delegates createForumTopic with an icon color', () => {
      TdLib.createForumTopic(CHAT, 'Releases', { iconColor: 0xffd67e });
      expect(mockMethods.createForumTopic).toHaveBeenLastCalledWith(CHAT, 'Releases', {
        iconColor: 0xffd67e,
      });
    });
  });

  describe('sendMessageAlbum', () => {
    const items = [
      { type: 'photo', path: '/a.jpg', caption: 'One', width: 640, height: 480 },
      { type: 'video', path: '/b.mp4', duration: 12, width: 1280, height: 720 },
    ];

    it('passes the items and an empty options object by default', () => {
      TdLib.sendMessageAlbum(CHAT, items);
      expect(mockMethods.sendMessageAlbum).toHaveBeenLastCalledWith(CHAT, items, {});
      expect(mockMethods.sendMessageAlbum.mock.lastCall[1]).toBe(items);
    });

    it('passes replyToMessageId through', () => {
      TdLib.sendMessageAlbum(CHAT, items, { replyToMessageId: 42 });
      expect(mockMethods.sendMessageAlbum).toHaveBeenLastCalledWith(CHAT, items, {
        replyToMessageId: 42,
      });
    });

    it('passes an empty array to native when items is not an array', () => {
      for (const bad of [undefined, null, 'x', 5, { type: 'photo', path: '/a.jpg' }]) {
        TdLib.sendMessageAlbum(CHAT, bad);
        expect(mockMethods.sendMessageAlbum).toHaveBeenLastCalledWith(CHAT, [], {});
      }
    });

    it('returns the native promise', async () => {
      mockMethods.sendMessageAlbum.mockResolvedValueOnce('{"@type":"messages","total_count":2}');
      await expect(TdLib.sendMessageAlbum(CHAT, items)).resolves.toBe(
        '{"@type":"messages","total_count":2}',
      );
    });
  });

  describe('chat members', () => {
    it('delegates getChatAdministrators', () => {
      TdLib.getChatAdministrators(CHAT);
      expect(mockMethods.getChatAdministrators).toHaveBeenLastCalledWith(CHAT);
    });

    it('delegates getSupergroupMembers with an empty options object by default', () => {
      TdLib.getSupergroupMembers(1234567890);
      expect(mockMethods.getSupergroupMembers).toHaveBeenLastCalledWith(1234567890, {});
    });

    it('delegates getSupergroupMembers with options', () => {
      const options = { filter: 'search', query: 'anna', offset: 200, limit: 50 };
      TdLib.getSupergroupMembers(1234567890, options);
      expect(mockMethods.getSupergroupMembers).toHaveBeenLastCalledWith(1234567890, options);
    });
  });

  describe('message links', () => {
    it('delegates getMessageLink with an empty options object by default', () => {
      TdLib.getMessageLink(CHAT, 55);
      expect(mockMethods.getMessageLink).toHaveBeenLastCalledWith(CHAT, 55, {});
    });

    it('delegates getMessageLink with options', () => {
      const options = { mediaTimestamp: 90, forAlbum: true, inMessageThread: false };
      TdLib.getMessageLink(CHAT, 55, options);
      expect(mockMethods.getMessageLink).toHaveBeenLastCalledWith(CHAT, 55, options);
    });

    it('delegates getMessageLinkInfo with the url', () => {
      TdLib.getMessageLinkInfo('https://t.me/telegram/1');
      expect(mockMethods.getMessageLinkInfo).toHaveBeenLastCalledWith('https://t.me/telegram/1');
    });

    it('passes "" to native when the url is not a string', () => {
      for (const bad of [undefined, null, 42, {}, new URL('https://t.me/telegram/1')]) {
        TdLib.getMessageLinkInfo(bad);
        expect(mockMethods.getMessageLinkInfo).toHaveBeenLastCalledWith('');
      }
    });
  });

  describe('muteChat', () => {
    it('delegates the mute duration', () => {
      TdLib.muteChat(CHAT, 3600);
      expect(mockMethods.muteChat).toHaveBeenLastCalledWith(CHAT, 3600);
      TdLib.muteChat(CHAT, 0);
      expect(mockMethods.muteChat).toHaveBeenLastCalledWith(CHAT, 0);
    });

    it('passes NaN to native when the duration is not a number', () => {
      for (const bad of [undefined, null, '3600', true, {}]) {
        TdLib.muteChat(CHAT, bad);
        expect(mockMethods.muteChat.mock.lastCall[0]).toBe(CHAT);
        expect(mockMethods.muteChat.mock.lastCall[1]).toBeNaN();
      }
    });

    it('returns the native promise', async () => {
      mockMethods.muteChat.mockResolvedValueOnce(true);
      await expect(TdLib.muteChat(CHAT, 60)).resolves.toBe(true);
    });
  });

  describe.each([
    ['sendMessageAlbum', (o) =>
      TdLib.sendMessageAlbum(CHAT, [{ type: 'document', path: '/a' }, { type: 'document', path: '/b' }], o)],
    ['getSupergroupMembers', (o) => TdLib.getSupergroupMembers(1234567890, o)],
    ['getMessageLink', (o) => TdLib.getMessageLink(CHAT, 55, o)],
    ['forwardMessages', (o) => TdLib.forwardMessages(CHAT, 777, [1], o)],
    ['pinChatMessage', (o) => TdLib.pinChatMessage(CHAT, 55, o)],
    ['searchChatMessages', (o) => TdLib.searchChatMessages(CHAT, 'x', o)],
    ['getForumTopics', (o) => TdLib.getForumTopics(CHAT, o)],
    ['getForumTopicHistory', (o) => TdLib.getForumTopicHistory(CHAT, 3, o)],
    ['createForumTopic', (o) => TdLib.createForumTopic(CHAT, 'Releases', o)],
  ])('%s options', (method, call) => {
    it('passes an empty options object for null', () => {
      call(null);
      expect(mockMethods[method].mock.lastCall.at(-1)).toEqual({});
    });

    it('rejects INVALID_INPUT for options that are not a plain object', async () => {
      mockMethods[method].mockClear();
      for (const options of ['text', 5, [], false]) {
        await expect(call(options)).rejects.toMatchObject({
          code: 'INVALID_INPUT',
          message: 'options must be an object',
        });
      }
      expect(mockMethods[method]).not.toHaveBeenCalled();
    });
  });

  describe('downloadFile', () => {
    it('passes an empty options object when none is given', () => {
      TdLib.downloadFile(10);
      expect(mockMethods.downloadFile).toHaveBeenLastCalledWith(10, {});
    });

    it('passes download options through', () => {
      const options = { priority: 32, synchronous: false, offset: 1024, limit: 4096 };
      TdLib.downloadFile(10, options);
      expect(mockMethods.downloadFile).toHaveBeenLastCalledWith(10, options);
    });

    it('passes an empty options object for null', () => {
      TdLib.downloadFile(10, null);
      expect(mockMethods.downloadFile).toHaveBeenLastCalledWith(10, {});
    });

    it('rejects INVALID_INPUT for options that are not a plain object', async () => {
      mockMethods.downloadFile.mockClear();
      await expect(TdLib.downloadFile(10, true)).rejects.toMatchObject({
        code: 'INVALID_INPUT',
        message: 'options must be an object',
      });
      expect(mockMethods.downloadFile).not.toHaveBeenCalled();
    });
  });
});

describe('react-native-tdlib (module not found)', () => {
  it('throws when the TurboModule is not registered', () => {
    jest.resetModules();
    jest.mock('react-native', () => ({
      TurboModuleRegistry: {
        get: () => null,
      },
    }));

    expect(() => require('../index')).toThrow(
      'TdLibModule not found. react-native-tdlib 3 needs the New Architecture'
    );
  });
});
