const { execFileSync } = require('child_process');
const fs = require('fs');
const path = require('path');

if (process.platform !== 'darwin') process.exit(0);

const root = path.resolve(__dirname, '..');
const source = path.join(root, 'desktop', 'native', 'apple_music_bridge.m');
const output = path.join(root, 'build', 'apple-music-bridge');
const tempDir = path.join(root, 'build', '.native');
const sdk = execFileSync('xcrun', ['--sdk', 'macosx', '--show-sdk-path'], { encoding: 'utf8' }).trim();
const targets = [
  { arch: 'arm64', triple: 'arm64-apple-macos12.0' },
  { arch: 'x86_64', triple: 'x86_64-apple-macos12.0' },
];

fs.mkdirSync(tempDir, { recursive: true });
for (const target of targets) {
  execFileSync('clang', [
    '-fobjc-arc',
    '-target', target.triple,
    '-isysroot', sdk,
    '-mmacosx-version-min=12.0',
    '-framework', 'Cocoa',
    '-framework', 'ApplicationServices',
    source,
    '-o', path.join(tempDir, `apple-music-bridge-${target.arch}`),
  ], { stdio: 'inherit' });
}

execFileSync('lipo', [
  '-create',
  path.join(tempDir, 'apple-music-bridge-arm64'),
  path.join(tempDir, 'apple-music-bridge-x86_64'),
  '-output', output,
], { stdio: 'inherit' });
fs.chmodSync(output, 0o755);
execFileSync('codesign', ['--force', '--sign', '-', '--identifier', 'com.mineradio.apple-music-bridge', output], {
  stdio: 'inherit',
});
console.log(`Built ${output}`);
