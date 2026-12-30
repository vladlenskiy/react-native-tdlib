/**
 * Methods Test Screen — exercises every method in the TdLib bridge.
 *
 * Two modes:
 *  - Safe: read-only calls only. Run "Run Safe Tests" to sweep most of the API.
 *  - Destructive: writes (sendMessage, sendPhoto, sendMessageAlbum, forwardMessages, muteChat, addComment, setOption, etc.). Each has its own button.
 *
 * Requirements: user must be authenticated on the Auth tab first.
 */

import React, {useCallback, useEffect, useMemo, useRef, useState} from 'react';
import {
  Button,
  NativeEventEmitter,
  NativeModules,
  ScrollView,
  StyleSheet,
  Text,
  TextInput,
  View,
} from 'react-native';
import TdLib from 'react-native-tdlib';

type Status = 'pending' | 'running' | 'pass' | 'fail' | 'skip';

interface TestResult {
  name: string;
  status: Status;
  message?: string;
  durationMs?: number;
}

const safeMethods = [
  'td_json_client_execute',
  'getTextEntities',
  'invoke',
  'getAuthorizationState',
  'getProfile',
  'getOption',
  'loadChats',
  'getChats',
  'searchChats',
  'searchPublicChat',
  'getChat',
  'openChat',
  'closeChat',
  'getChatHistory',
  'viewMessages',
  'getMessage',
  'getMessagesCompat',
  'getMessageThread',
  'getMessageThreadHistory',
  'getChatMessagePosition',
  'searchChatMessages',
  'getMessageLink',
  'getMessageLinkInfo',
  'getForumTopics',
  'getForumTopicHistory',
  'getAddedReactions',
  'getUserProfile',
  'getUserFull',
  'getUserProfilePhotos',
  'getUsersCompat',
  'getChatMember',
  'getSupergroup',
  'getChatAdministrators',
  'getSupergroupMembers',
  'getFile',
  'downloadFile',
  'downloadFileByRemoteId',
  'cancelDownloadFile',
  'cancelDownloadByRemoteId',
  'createPrivateChat',
  'echoToJs',
  'addListener',
  'removeListeners',
];

const destructiveMethods = [
  'sendMessage',
  'setOption',
  'addMessageReaction',
  'removeMessageReaction',
  'addComment',
  'addChannelComment',
  'deleteComment',
  'deleteMessages',
  'sendPhoto',
  'sendVideo',
  'sendDocument',
  'sendVoiceNote',
  'sendMessageAlbum',
  'editMessageText',
  'editMessageCaption',
  'forwardMessages',
  'pinChatMessage',
  'unpinChatMessage',
  'sendChatAction',
  'muteChat',
  'createForumTopic',
  'joinChat',
  'leaveChat',
  'verifyPhoneNumber',
  'verifyPassword',
  'login',
  'startTdLib',
  'logout',
  'destroy',
  'td_json_client_create',
  'td_json_client_send',
  'td_json_client_receive',
];

const tdlibModule = NativeModules.TdLibModule;
const eventEmitter = new NativeEventEmitter(tdlibModule);

// sendMessage resolves with a message that is still being sent; its id is
// temporary. The server id arrives in updateMessageSendSucceeded. Start
// tracking before sending so an update that comes first is not missed.
function trackSentMessages() {
  const outcomes = new Map<number, {id?: number; error?: string}>();
  const waiters = new Map<number, () => void>();
  const sub = eventEmitter.addListener('tdlib-update', (e: any) => {
    if (
      e?.type !== 'updateMessageSendSucceeded' &&
      e?.type !== 'updateMessageSendFailed'
    ) {
      return;
    }
    let u: any;
    try {
      u = JSON.parse(e.raw);
    } catch {
      return;
    }
    const oldId = u?.old_message_id;
    if (typeof oldId !== 'number') {
      return;
    }
    outcomes.set(
      oldId,
      e.type === 'updateMessageSendSucceeded'
        ? {id: u?.message?.id}
        : {error: u?.error?.message ?? 'message failed to send'},
    );
    waiters.get(oldId)?.();
  });
  const waitFor = (tempId: number, timeoutMs = 15000) =>
    new Promise<number>((resolve, reject) => {
      const settle = () => {
        const o = outcomes.get(tempId);
        if (!o) {
          return false;
        }
        clearTimeout(timer);
        waiters.delete(tempId);
        if (o.id) {
          resolve(o.id);
        } else {
          reject(new Error(o.error));
        }
        return true;
      };
      const timer = setTimeout(() => {
        waiters.delete(tempId);
        reject(new Error('message was not sent in time'));
      }, timeoutMs);
      if (!settle()) {
        waiters.set(tempId, () => {
          settle();
        });
      }
    });
  return {waitFor, stop: () => sub.remove()};
}

const MethodsTestExample: React.FC = () => {
  const [results, setResults] = useState<Record<string, TestResult>>(() => {
    const init: Record<string, TestResult> = {};
    [...safeMethods, ...destructiveMethods].forEach(m => {
      init[m] = {name: m, status: 'pending'};
    });
    return init;
  });
  const [authOk, setAuthOk] = useState(false);
  const [authState, setAuthState] = useState('...');
  const [eventsSeen, setEventsSeen] = useState(0);
  const [sampleChatId, setSampleChatId] = useState<string>('');
  const [sampleMessageId, setSampleMessageId] = useState<string>('');
  const [sampleUserId, setSampleUserId] = useState<string>('');
  const [testMessageText, setTestMessageText] = useState('Hello from test');
  // A local file for the sendPhoto / sendVideo / sendDocument / sendVoiceNote
  // buttons. On Android it must be a file path, not a content:// URI.
  const [sampleFilePath, setSampleFilePath] = useState('');
  const [log, setLog] = useState<string[]>([]);

  const discoveredRef = useRef<{
    chatId?: number;
    messageId?: number;
    // A photo or video, for getChatMessagePosition with a media filter.
    mediaMessageId?: number;
    userId?: number;
    fileId?: number;
  }>({});

  const appendLog = useCallback((line: string) => {
    setLog(prev => [line, ...prev.slice(0, 99)]);
  }, []);

  const setResult = useCallback((name: string, r: Partial<TestResult>) => {
    setResults(prev => ({...prev, [name]: {...prev[name], ...r, name}}));
  }, []);

  useEffect(() => {
    const sub = eventEmitter.addListener('tdlib-update', _e => {
      setEventsSeen(n => n + 1);
    });
    TdLib.getAuthorizationState()
      .then(r => {
        const type = JSON.parse(r)['@type'];
        setAuthState(type);
        setAuthOk(type === 'authorizationStateReady');
      })
      .catch(e => setAuthState(`err: ${e.message}`));
    return () => sub.remove();
  }, []);

  const run = useCallback(
    async (name: string, fn: () => Promise<unknown>, opts?: {skipReason?: string}) => {
      if (opts?.skipReason) {
        setResult(name, {status: 'skip', message: opts.skipReason});
        return;
      }
      setResult(name, {status: 'running'});
      const t0 = Date.now();
      try {
        const out = await fn();
        const durationMs = Date.now() - t0;
        const preview =
          typeof out === 'string'
            ? out.slice(0, 80)
            : JSON.stringify(out ?? null).slice(0, 80);
        setResult(name, {status: 'pass', message: preview, durationMs});
        appendLog(`✓ ${name} (${durationMs}ms): ${preview}`);
      } catch (e: any) {
        const durationMs = Date.now() - t0;
        setResult(name, {
          status: 'fail',
          message: e?.message ?? String(e),
          durationMs,
        });
        appendLog(`✗ ${name} (${durationMs}ms): ${e?.message ?? e}`);
      }
    },
    [appendLog, setResult],
  );

  const runSafeTests = useCallback(async () => {
    if (!authOk) {
      appendLog('⚠ Not authorized. Go to Auth tab first.');
      return;
    }

    // Event emitter scaffolding
    await run('addListener', async () => {
      TdLib.addListener('tdlib-update');
      return 'registered';
    });
    await run('removeListeners', async () => {
      TdLib.removeListeners(0);
      return 'ok';
    });
    await run('echoToJs', async () => {
      TdLib.echoToJs({hello: 'world'});
      return 'emitted';
    });

    // Base API helper example
    await run('td_json_client_execute', () =>
      TdLib.td_json_client_execute({
        '@type': 'getTextEntities',
        text: '@telegram /test_command https://telegram.org #test',
      }),
    );
    await run('getTextEntities', () =>
      TdLib.getTextEntities('@telegram /test_command https://telegram.org #test'),
    );
    await run('invoke', () =>
      TdLib.invoke({'@type': 'getOption', name: 'version'}),
    );

    // High-level basics
    await run('getAuthorizationState', () => TdLib.getAuthorizationState());
    await run('getProfile', async () => {
      const r = await TdLib.getProfile();
      const me = JSON.parse(r);
      if (me.id) {
        discoveredRef.current.userId = me.id;
        setSampleUserId(String(me.id));
      }
      return r;
    });

    // Options
    await run('getOption', () => TdLib.getOption('version'));

    // Chat list
    await run('loadChats', () => TdLib.loadChats(20));
    await run('getChats', async () => {
      const r = await TdLib.getChats(20);
      const arr = JSON.parse(r);
      if (arr.length) {
        discoveredRef.current.chatId = arr[0].id;
        setSampleChatId(String(arr[0].id));
      }
      return `${arr.length} chats`;
    });

    await run('searchChats', () => TdLib.searchChats('', 10));
    await run('searchPublicChat', () => TdLib.searchPublicChat('telegram'));

    const cid = discoveredRef.current.chatId;
    if (cid) {
      await run('getChat', () => TdLib.getChat(cid));
      await run('openChat', async () => {
        const r = await TdLib.openChat(cid);
        return r;
      });
      await run('getChatHistory', async () => {
        const hist = await TdLib.getChatHistory(cid, 0, 20, 0);
        if (hist.length) {
          const first = JSON.parse(hist[0].raw_json);
          if (first.id) {
            discoveredRef.current.messageId = first.id;
            setSampleMessageId(String(first.id));
          }
          const media = hist
            .map(h => JSON.parse(h.raw_json))
            .find(m =>
              ['messagePhoto', 'messageVideo'].includes(m.content?.['@type']),
            );
          discoveredRef.current.mediaMessageId = media?.id;
        }
        return `${hist.length} messages`;
      });
      await run('viewMessages', async () => {
        const mid = discoveredRef.current.messageId;
        if (!mid) return 'no message';
        return TdLib.viewMessages(cid, [mid], false);
      });
      await run('getMessage', async () => {
        const mid = discoveredRef.current.messageId;
        if (!mid) {
          throw new Error('no discovered messageId');
        }
        return TdLib.getMessage(cid, mid);
      });
      await run('getMessagesCompat', async () => {
        const mid = discoveredRef.current.messageId;
        if (!mid) {
          throw new Error('no discovered messageId');
        }
        return TdLib.getMessagesCompat(cid, [mid]);
      });
      const mediaId = discoveredRef.current.mediaMessageId;
      await run(
        'getChatMessagePosition',
        () =>
          TdLib.getChatMessagePosition(
            cid,
            mediaId ?? 0,
            0,
            'searchMessagesFilterPhotoAndVideo',
          ),
        mediaId
          ? undefined
          : {skipReason: 'no photo or video in the last 20 messages'},
      );
      await run('searchChatMessages', () =>
        TdLib.searchChatMessages(cid, '', {filter: 'photoAndVideo', limit: 10}),
      );
      await run('getMessageThread', async () => {
        const mid = discoveredRef.current.messageId;
        if (!mid) {
          throw new Error('no discovered messageId');
        }
        return TdLib.getMessageThread(cid, mid);
      });
      await run('getMessageThreadHistory', async () => {
        const mid = discoveredRef.current.messageId;
        if (!mid) {
          throw new Error('no discovered messageId');
        }
        return TdLib.getMessageThreadHistory(cid, mid, 0, 0, 20);
      });
      await run('getAddedReactions', async () => {
        const mid = discoveredRef.current.messageId;
        if (!mid) {
          throw new Error('no discovered messageId');
        }
        return TdLib.getAddedReactions(cid, mid);
      });
      await run('closeChat', () => TdLib.closeChat(cid));

      // Chat member / supergroup probing
      const me = discoveredRef.current.userId;
      if (me) {
        await run('getChatMember', () => TdLib.getChatMember(cid, me));
      } else {
        setResult('getChatMember', {
          status: 'skip',
          message: 'no discovered userId',
        });
      }

      const chatJson = await TdLib.getChat(cid).catch(() => null);
      let supergroupId = 0;
      let chatType = '';
      if (chatJson) {
        try {
          const chat = JSON.parse(chatJson.raw);
          chatType = chat?.type?.['@type'] ?? chat?.type?._ ?? '';
          if (chatType === 'chatTypeSupergroup') {
            supergroupId = chat.type.supergroup_id ?? chat.type.supergroupId ?? 0;
          }
        } catch {}
      }
      const forum: {isForum?: boolean; topicId?: number} = {};
      if (supergroupId) {
        await run('getSupergroup', async () => {
          const r = await TdLib.getSupergroup(supergroupId);
          try {
            forum.isForum = !!JSON.parse(r.raw)?.is_forum;
          } catch {}
          return r;
        });
      } else {
        setResult('getSupergroup', {
          status: 'skip',
          message: 'no supergroup chat found; run Destructive/Manual',
        });
      }

      // Administrators exist only in groups and channels.
      await run(
        'getChatAdministrators',
        () => TdLib.getChatAdministrators(cid),
        chatType === 'chatTypeSupergroup' || chatType === 'chatTypeBasicGroup'
          ? undefined
          : {skipReason: 'first chat is not a group or channel'},
      );
      // Members need supergroupFullInfo.can_get_members, so this can fail in
      // channels where the user is not an administrator.
      await run(
        'getSupergroupMembers',
        () => TdLib.getSupergroupMembers(supergroupId, {limit: 10}),
        supergroupId ? undefined : {skipReason: 'first chat is not a supergroup'},
      );

      // Message links exist only in supergroups and channels.
      const linkMessageId = discoveredRef.current.messageId;
      let messageLink = '';
      await run(
        'getMessageLink',
        async () => {
          const r = await TdLib.getMessageLink(cid, linkMessageId ?? 0);
          messageLink = JSON.parse(r)?.link ?? '';
          return r;
        },
        supergroupId && linkMessageId
          ? undefined
          : {skipReason: 'needs a message in a supergroup or channel'},
      );
      // Falls back to a public post when the chat gave no link.
      await run('getMessageLinkInfo', () =>
        TdLib.getMessageLinkInfo(messageLink || 'https://t.me/telegram/1'),
      );

      // Forum topics need a forum supergroup.
      if (forum.isForum) {
        await run('getForumTopics', async () => {
          const r = await TdLib.getForumTopics(cid, {limit: 10});
          forum.topicId = JSON.parse(r)?.topics?.[0]?.info?.forum_topic_id;
          return r;
        });
        const topicId = forum.topicId;
        await run(
          'getForumTopicHistory',
          () => TdLib.getForumTopicHistory(cid, topicId ?? 0, {limit: 10}),
          topicId ? undefined : {skipReason: 'forum has no topics'},
        );
      } else {
        ['getForumTopics', 'getForumTopicHistory'].forEach(m =>
          setResult(m, {status: 'skip', message: 'first chat is not a forum'}),
        );
      }
    } else {
      const chatDependent = [
        'getChat',
        'openChat',
        'closeChat',
        'getChatHistory',
        'viewMessages',
        'getMessage',
        'getMessagesCompat',
        'getChatMessagePosition',
        'searchChatMessages',
        'getForumTopics',
        'getForumTopicHistory',
        'getMessageThread',
        'getMessageThreadHistory',
        'getAddedReactions',
        'getChatMember',
        'getSupergroup',
        'getChatAdministrators',
        'getSupergroupMembers',
        'getMessageLink',
        'getMessageLinkInfo',
      ];
      chatDependent.forEach(m =>
        setResult(m, {status: 'skip', message: 'no chat discovered'}),
      );
    }

    // User methods
    const uid = discoveredRef.current.userId;
    if (uid) {
      await run('getUserProfile', () => TdLib.getUserProfile(uid));
      await run('getUserFull', () => TdLib.getUserFull(uid));
      await run('getUserProfilePhotos', () =>
        TdLib.getUserProfilePhotos(uid, 0, 10),
      );
      await run('getUsersCompat', () => TdLib.getUsersCompat([uid]));
      await run('createPrivateChat', async () => {
        const r = await TdLib.createPrivateChat(uid);
        return r;
      });
    } else {
      ['getUserProfile', 'getUserFull', 'getUserProfilePhotos', 'getUsersCompat', 'createPrivateChat']
        .forEach(m => setResult(m, {status: 'skip', message: 'no discovered userId'}));
    }

    // File ops — probe with file_id=1 (may not exist, but exercises the bridge)
    await run('getFile', () => TdLib.getFile(1).catch(e => ({err: e.message})) as any);
    // synchronous: false so the sweep does not wait for a whole file.
    await run('downloadFile', () =>
      TdLib.downloadFile(1, {synchronous: false}).catch(e => ({
        err: e.message,
      })) as any,
    );
    await run('downloadFileByRemoteId', () =>
      TdLib.downloadFileByRemoteId('nonexistent').catch(
        e => ({err: e.message}),
      ) as any,
    );
    await run('cancelDownloadFile', () =>
      TdLib.cancelDownloadFile(1, true).catch(e => ({err: e.message})) as any,
    );
    await run('cancelDownloadByRemoteId', () =>
      TdLib.cancelDownloadByRemoteId('nonexistent', true).catch(
        e => ({err: e.message}),
      ) as any,
    );

    appendLog('— Safe sweep done —');
  }, [appendLog, authOk, run, setResult]);

  // Destructive/manual actions
  const runSendMessage = useCallback(async () => {
    const cid = Number(sampleChatId);
    if (!cid) {
      appendLog('⚠ set sampleChatId first');
      return;
    }
    await run('sendMessage', () => TdLib.sendMessage(cid, testMessageText));
  }, [appendLog, run, sampleChatId, testMessageText]);

  const runSetOption = useCallback(async () => {
    await run('setOption', () =>
      TdLib.setOption('online', {type: 'boolean', value: true}),
    );
  }, [run]);

  const runAddReaction = useCallback(async () => {
    const cid = Number(sampleChatId);
    const mid = Number(sampleMessageId);
    if (!cid || !mid) {
      appendLog('⚠ set sampleChatId+sampleMessageId first');
      return;
    }
    await run('addMessageReaction', () =>
      TdLib.addMessageReaction(cid, mid, '👍'),
    );
  }, [appendLog, run, sampleChatId, sampleMessageId]);

  const runRemoveReaction = useCallback(async () => {
    const cid = Number(sampleChatId);
    const mid = Number(sampleMessageId);
    if (!cid || !mid) {
      appendLog('⚠ set sampleChatId+sampleMessageId first');
      return;
    }
    await run('removeMessageReaction', () =>
      TdLib.removeMessageReaction(cid, mid, '👍'),
    );
  }, [appendLog, run, sampleChatId, sampleMessageId]);

  const runJoinChat = useCallback(async () => {
    const cid = Number(sampleChatId);
    if (!cid) {
      appendLog('⚠ set sampleChatId first');
      return;
    }
    await run('joinChat', () => TdLib.joinChat(cid));
  }, [appendLog, run, sampleChatId]);

  const runLeaveChat = useCallback(async () => {
    const cid = Number(sampleChatId);
    if (!cid) {
      appendLog('⚠ set sampleChatId first');
      return;
    }
    await run('leaveChat', () => TdLib.leaveChat(cid));
  }, [appendLog, run, sampleChatId]);

  const runAddComment = useCallback(async () => {
    const cid = Number(sampleChatId);
    if (!cid) {
      appendLog('⚠ set sampleChatId first');
      return;
    }
    await run('addComment', () =>
      TdLib.addComment(cid, 0, 0, 'Test comment from example'),
    );
  }, [appendLog, run, sampleChatId]);

  const runChannelComment = useCallback(async () => {
    const channelId = Number(sampleChatId);
    const postId = Number(sampleMessageId);
    if (!channelId || !postId) {
      appendLog('⚠ set sampleChatId (channel) + sampleMessageId (post) first');
      return;
    }
    let target: {chatId: number; threadId: number; messageId?: number} | null =
      null;
    await run('addChannelComment', async () => {
      const info = JSON.parse(
        (await TdLib.getMessageThread(channelId, postId)).raw,
      );
      if (!info?.message_thread_id) {
        throw new Error('post has no comment thread');
      }
      const tracker = trackSentMessages();
      try {
        const sent = JSON.parse(
          await TdLib.addChannelComment(
            info.chat_id,
            info.message_thread_id,
            'Test channel comment from example',
          ),
        );
        const messageId = sent?.sending_state
          ? await tracker.waitFor(sent.id)
          : sent?.id;
        target = {
          chatId: info.chat_id,
          threadId: info.message_thread_id,
          messageId,
        };
        return {...sent, id: messageId};
      } finally {
        tracker.stop();
      }
    });
    const t = target as {chatId: number; threadId: number; messageId?: number} | null;
    if (t?.messageId) {
      setSampleChatId(String(t.chatId));
      setSampleMessageId(String(t.messageId));
      appendLog('sample ids now point at the new comment (deleteComment removes it)');
    }
  }, [appendLog, run, sampleChatId, sampleMessageId]);

  const runDeleteComment = useCallback(async () => {
    const cid = Number(sampleChatId);
    const mid = Number(sampleMessageId);
    if (!cid || !mid) {
      appendLog('⚠ set sampleChatId+sampleMessageId first');
      return;
    }
    await run('deleteComment', () => TdLib.deleteComment(cid, mid));
  }, [appendLog, run, sampleChatId, sampleMessageId]);

  const runDeleteMessages = useCallback(async () => {
    const cid = Number(sampleChatId);
    const mids = sampleMessageId
      .split(',')
      .map(id => Number(id.trim()))
      .filter(id => Number.isFinite(id) && id > 0);
    if (!cid || mids.length === 0) {
      appendLog('⚠ set sampleChatId+sampleMessageId first');
      return;
    }
    await run('deleteMessages', () => TdLib.deleteMessages(cid, mids));
  }, [appendLog, run, sampleChatId, sampleMessageId]);

  const runSendFile = useCallback(
    async (
      name: 'sendPhoto' | 'sendVideo' | 'sendDocument' | 'sendVoiceNote',
    ) => {
      const cid = Number(sampleChatId);
      const path = sampleFilePath.trim();
      if (!cid || !path) {
        appendLog('⚠ set sampleChatId + a local file path first');
        return;
      }
      const options = {caption: testMessageText};
      await run(name, () => {
        switch (name) {
          case 'sendPhoto':
            return TdLib.sendPhoto(cid, path, options);
          case 'sendVideo':
            return TdLib.sendVideo(cid, path, {...options, supportsStreaming: true});
          case 'sendDocument':
            return TdLib.sendDocument(cid, path, options);
          case 'sendVoiceNote':
            return TdLib.sendVoiceNote(cid, path, options);
        }
      });
    },
    [appendLog, run, sampleChatId, sampleFilePath, testMessageText],
  );

  // Sends the sample file twice as a two-document album.
  const runSendAlbum = useCallback(async () => {
    const cid = Number(sampleChatId);
    const path = sampleFilePath.trim();
    if (!cid || !path) {
      appendLog('⚠ set sampleChatId + a local file path first');
      return;
    }
    await run('sendMessageAlbum', () =>
      TdLib.sendMessageAlbum(cid, [
        {type: 'document', path, caption: testMessageText},
        {type: 'document', path},
      ]),
    );
  }, [appendLog, run, sampleChatId, sampleFilePath, testMessageText]);

  const runMute = useCallback(
    async (seconds: number) => {
      const cid = Number(sampleChatId);
      if (!cid) {
        appendLog('⚠ set sampleChatId first');
        return;
      }
      await run('muteChat', () => TdLib.muteChat(cid, seconds));
    },
    [appendLog, run, sampleChatId],
  );

  const runEditText = useCallback(async () => {
    const cid = Number(sampleChatId);
    const mid = Number(sampleMessageId);
    if (!cid || !mid) {
      appendLog('⚠ set sampleChatId+sampleMessageId first');
      return;
    }
    await run('editMessageText', () =>
      TdLib.editMessageText(cid, mid, testMessageText),
    );
  }, [appendLog, run, sampleChatId, sampleMessageId, testMessageText]);

  const runEditCaption = useCallback(async () => {
    const cid = Number(sampleChatId);
    const mid = Number(sampleMessageId);
    if (!cid || !mid) {
      appendLog('⚠ set sampleChatId+sampleMessageId (a media message) first');
      return;
    }
    await run('editMessageCaption', () =>
      TdLib.editMessageCaption(cid, mid, testMessageText),
    );
  }, [appendLog, run, sampleChatId, sampleMessageId, testMessageText]);

  // Forwards the sample message(s) into the same chat.
  const runForward = useCallback(async () => {
    const cid = Number(sampleChatId);
    const mids = sampleMessageId
      .split(',')
      .map(id => Number(id.trim()))
      .filter(id => Number.isFinite(id) && id > 0)
      .sort((a, b) => a - b);
    if (!cid || mids.length === 0) {
      appendLog('⚠ set sampleChatId+sampleMessageId first');
      return;
    }
    await run('forwardMessages', () => TdLib.forwardMessages(cid, cid, mids));
  }, [appendLog, run, sampleChatId, sampleMessageId]);

  const runPin = useCallback(async () => {
    const cid = Number(sampleChatId);
    const mid = Number(sampleMessageId);
    if (!cid || !mid) {
      appendLog('⚠ set sampleChatId+sampleMessageId first');
      return;
    }
    await run('pinChatMessage', () =>
      TdLib.pinChatMessage(cid, mid, {disableNotification: true}),
    );
  }, [appendLog, run, sampleChatId, sampleMessageId]);

  const runUnpin = useCallback(async () => {
    const cid = Number(sampleChatId);
    const mid = Number(sampleMessageId);
    if (!cid || !mid) {
      appendLog('⚠ set sampleChatId+sampleMessageId first');
      return;
    }
    await run('unpinChatMessage', () => TdLib.unpinChatMessage(cid, mid));
  }, [appendLog, run, sampleChatId, sampleMessageId]);

  const runChatAction = useCallback(async () => {
    const cid = Number(sampleChatId);
    if (!cid) {
      appendLog('⚠ set sampleChatId first');
      return;
    }
    await run('sendChatAction', () => TdLib.sendChatAction(cid, 'typing'));
  }, [appendLog, run, sampleChatId]);

  const runCreateTopic = useCallback(async () => {
    const cid = Number(sampleChatId);
    if (!cid) {
      appendLog('⚠ set sampleChatId (a forum supergroup) first');
      return;
    }
    await run('createForumTopic', () =>
      TdLib.createForumTopic(cid, 'Test topic from example', {
        iconColor: 0x6fb9f0,
      }),
    );
  }, [appendLog, run, sampleChatId]);

  const stats = useMemo(() => {
    const vals = Object.values(results);
    return {
      pass: vals.filter(v => v.status === 'pass').length,
      fail: vals.filter(v => v.status === 'fail').length,
      skip: vals.filter(v => v.status === 'skip').length,
      running: vals.filter(v => v.status === 'running').length,
      pending: vals.filter(v => v.status === 'pending').length,
      total: vals.length,
    };
  }, [results]);

  const renderRow = (name: string) => {
    const r = results[name];
    const icon = {
      pending: '·',
      running: '⟳',
      pass: '✓',
      fail: '✗',
      skip: '—',
    }[r.status];
    const color = {
      pending: '#999',
      running: '#007AFF',
      pass: 'green',
      fail: 'red',
      skip: 'gray',
    }[r.status];
    return (
      <View key={name} style={styles.row}>
        <Text style={[styles.rowIcon, {color}]}>{icon}</Text>
        <Text style={styles.rowName}>{name}</Text>
        <Text style={styles.rowMsg} numberOfLines={1}>
          {r.message ?? ''}
        </Text>
      </View>
    );
  };

  return (
    <ScrollView style={styles.container} contentContainerStyle={styles.content}>
      <Text style={styles.title}>Methods Test</Text>
      <Text style={[styles.status, {color: authOk ? 'green' : 'red'}]}>
        Auth: {authState} • events seen: {eventsSeen}
      </Text>
      <Text style={styles.statsLine}>
        ✓ {stats.pass} ✗ {stats.fail} — {stats.skip} · {stats.pending} /
        {' '}
        {stats.total}
      </Text>

      <Button title="Run Safe Tests (read-only)" onPress={runSafeTests} />

      <Text style={styles.section}>Safe / read-only ({safeMethods.length})</Text>
      {safeMethods.map(renderRow)}

      <View style={styles.divider} />

      <Text style={styles.section}>Destructive (manual)</Text>
      <Text style={styles.note}>
        Sample IDs (populated by safe run; editable):
      </Text>
      <TextInput
        value={sampleChatId}
        onChangeText={setSampleChatId}
        placeholder="chatId"
        placeholderTextColor="gray"
        style={styles.input}
      />
      <TextInput
        value={sampleMessageId}
        onChangeText={setSampleMessageId}
        placeholder="messageId or id1,id2"
        placeholderTextColor="gray"
        style={styles.input}
      />
      <TextInput
        value={sampleUserId}
        onChangeText={setSampleUserId}
        placeholder="userId"
        placeholderTextColor="gray"
        style={styles.input}
      />
      <TextInput
        value={testMessageText}
        onChangeText={setTestMessageText}
        style={styles.input}
      />
      <TextInput
        value={sampleFilePath}
        onChangeText={setSampleFilePath}
        placeholder="local file path for send* (not content://)"
        placeholderTextColor="gray"
        autoCapitalize="none"
        style={styles.input}
      />

      <View style={styles.buttonGrid}>
        <Button title="sendMessage" onPress={runSendMessage} />
        <Button title="setOption" onPress={runSetOption} />
        <Button title="addMessageReaction" onPress={runAddReaction} />
        <Button title="removeMessageReaction" onPress={runRemoveReaction} />
        <Button title="addComment (no topic)" onPress={runAddComment} />
        <Button title="Channel comment" onPress={runChannelComment} />
        <Button title="deleteComment" onPress={runDeleteComment} />
        <Button title="deleteMessages" onPress={runDeleteMessages} />
        <Button title="sendPhoto" onPress={() => runSendFile('sendPhoto')} />
        <Button title="sendVideo" onPress={() => runSendFile('sendVideo')} />
        <Button title="sendDocument" onPress={() => runSendFile('sendDocument')} />
        <Button title="sendVoiceNote" onPress={() => runSendFile('sendVoiceNote')} />
        <Button title="sendMessageAlbum (file x2)" onPress={runSendAlbum} />
        <Button title="editMessageText" onPress={runEditText} />
        <Button title="editMessageCaption" onPress={runEditCaption} />
        <Button title="forwardMessages (same chat)" onPress={runForward} />
        <Button title="pinChatMessage" onPress={runPin} />
        <Button title="unpinChatMessage" onPress={runUnpin} />
        <Button title="sendChatAction (typing)" onPress={runChatAction} />
        <Button title="muteChat (1 h)" onPress={() => runMute(3600)} />
        <Button title="muteChat (unmute)" onPress={() => runMute(0)} />
        <Button title="createForumTopic" onPress={runCreateTopic} />
        <Button title="joinChat" onPress={runJoinChat} />
        <Button title="leaveChat" onPress={runLeaveChat} />
      </View>

      <Text style={styles.note}>Session lifecycle (use with care):</Text>
      <View style={styles.buttonGrid}>
        <Button
          title="logout"
          color="#d33"
          onPress={() => run('logout', () => TdLib.logout())}
        />
        <Button
          title="destroy"
          color="#d33"
          onPress={() => run('destroy', () => TdLib.destroy())}
        />
      </View>

      <Text style={styles.note}>
        login / verifyPhoneNumber / verifyPassword / startTdLib /
        td_json_client_* — exercised from Auth + Base tabs respectively.
      </Text>

      {destructiveMethods.map(renderRow)}

      <View style={styles.divider} />
      <Text style={styles.section}>Log</Text>
      {log.map((line, i) => (
        <Text key={i} style={styles.logLine}>
          {line}
        </Text>
      ))}
    </ScrollView>
  );
};

const styles = StyleSheet.create({
  container: {flex: 1, backgroundColor: 'white'},
  content: {padding: 8, paddingBottom: 40},
  title: {fontSize: 18, alignSelf: 'center', marginBottom: 10},
  status: {fontSize: 13, textAlign: 'center', marginBottom: 6},
  statsLine: {fontSize: 13, textAlign: 'center', marginBottom: 8},
  section: {fontSize: 14, fontWeight: 'bold', marginTop: 14, marginBottom: 4},
  note: {fontSize: 12, color: 'gray', marginTop: 6},
  input: {
    padding: 6,
    borderRadius: 8,
    borderWidth: 1,
    borderColor: '#ccc',
    height: 36,
    marginVertical: 4,
    color: 'black',
  },
  row: {
    flexDirection: 'row',
    alignItems: 'center',
    paddingVertical: 2,
  },
  rowIcon: {width: 18, fontSize: 14, fontWeight: 'bold'},
  rowName: {width: 200, fontSize: 12, fontFamily: 'monospace'},
  rowMsg: {flex: 1, fontSize: 11, color: '#555'},
  divider: {height: 1, backgroundColor: '#ddd', marginVertical: 12},
  buttonGrid: {
    flexDirection: 'row',
    flexWrap: 'wrap',
    gap: 4,
  },
  logLine: {fontSize: 10, fontFamily: 'monospace', color: '#333'},
});

export default MethodsTestExample;
