/* global jest */
import {NativeModules} from 'react-native';

// The native TDLib module does not exist under Jest. Every method resolves
// with an empty JSON object; the event emitter methods are no-ops. Symbol
// keys and `then` stay undefined so the mock can be printed and is not
// mistaken for a promise.
NativeModules.TdLibModule = new Proxy(
  {addListener: () => {}, removeListeners: () => {}},
  {
    get: (target, name) => {
      if (name in target) {
        return target[name];
      }
      if (typeof name !== 'string' || name === 'then') {
        return undefined;
      }
      target[name] = jest.fn(() => Promise.resolve('{}'));
      return target[name];
    },
  },
);
