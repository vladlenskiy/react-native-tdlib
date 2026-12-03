/* global jest */
import {NativeModules} from 'react-native';

// The native TDLib module does not exist under Jest. Every method resolves
// with an empty JSON object; the event emitter methods are no-ops.
NativeModules.TdLibModule = new Proxy(
  {addListener: () => {}, removeListeners: () => {}},
  {
    get: (target, name) =>
      name in target
        ? target[name]
        : (target[name] = jest.fn(() => Promise.resolve('{}'))),
  },
);
