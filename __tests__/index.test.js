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
    it('exports exactly 55 methods', () => {
      expect(Object.keys(TdLib)).toHaveLength(55);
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
