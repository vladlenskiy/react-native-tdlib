// Keeps the TurboModule spec (src/NativeTdLib.ts) in step with the JS API.
// Codegen builds the native interfaces from the spec, so a method missing
// there would not exist on either platform.
const fs = require('fs');
const path = require('path');

const specSource = fs.readFileSync(
  path.join(__dirname, '..', 'src', 'NativeTdLib.ts'),
  'utf8',
);
const specBody = specSource.slice(
  specSource.indexOf('export interface Spec'),
  specSource.indexOf('export default'),
);
const specMethods = [...specBody.matchAll(/^\s+(\w+)\(/gm)].map((m) => m[1]);

jest.mock('react-native', () => ({
  TurboModuleRegistry: {
    get: () => new Proxy({}, { get: () => jest.fn() }),
  },
}));

describe('TurboModule spec', () => {
  it('declares every method that index.js exports', () => {
    const TdLib = require('../index').default;
    const missing = Object.keys(TdLib).filter((name) => !specMethods.includes(name));
    expect(missing).toEqual([]);
  });

  it('declares each method once', () => {
    expect(new Set(specMethods).size).toBe(specMethods.length);
  });

  // index.js always passes an object for these, so the spec must take one.
  it.each([
    'sendPhoto',
    'sendVideo',
    'sendDocument',
    'sendVoiceNote',
    'sendMessageAlbum',
    'forwardMessages',
    'pinChatMessage',
    'searchChatMessages',
    'getMessageLink',
    'getSupergroupMembers',
    'getForumTopics',
    'getForumTopicHistory',
    'createForumTopic',
    'downloadFile',
  ])('declares %s with a trailing options object', (name) => {
    const match = specBody.match(new RegExp(`^\\s+${name}\\(([^)]*)\\)`, 'm'));
    expect(match).not.toBeNull();
    expect(match[1].replace(/\s+/g, ' ').trim()).toMatch(/options: UnsafeObject,?$/);
  });

  // index.js passes an array here, never anything else.
  it('declares sendMessageAlbum items as an array of objects', () => {
    const match = specBody.match(/^\s+sendMessageAlbum\(([^)]*)\)/m);
    expect(match[1]).toMatch(/items: ReadonlyArray<UnsafeObject>/);
  });
});
