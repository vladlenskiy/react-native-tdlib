const path = require('path');
const {getDefaultConfig, mergeConfig} = require('@react-native/metro-config');

const projectRoot = __dirname;
const packageRoot = path.resolve(projectRoot, '..');

// Matches everything under packageRoot/<subdir>, whatever characters the
// checkout path contains.
const under = subdir =>
  new RegExp(
    `^${path.join(packageRoot, subdir).replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}[\\/].*`,
  );

/**
 * Metro configuration
 * https://reactnative.dev/docs/metro
 *
 * react-native-tdlib is installed from the parent directory (file:../), so
 * Metro watches the parent and resolves its imports from this app's
 * node_modules. The parent's own react and react-native are blocked to avoid
 * loading two copies.
 *
 * @type {import('@react-native/metro-config').MetroConfig}
 */
const config = {
  watchFolders: [packageRoot],
  resolver: {
    extraNodeModules: new Proxy(
      {},
      {
        get: (_target, name) =>
          name === 'react-native-tdlib'
            ? packageRoot
            : path.join(projectRoot, 'node_modules', String(name)),
      },
    ),
    blockList: [
      under('node_modules/react'),
      under('node_modules/react-native'),
      under('.claude'),
    ],
  },
};

module.exports = mergeConfig(getDefaultConfig(projectRoot), config);
