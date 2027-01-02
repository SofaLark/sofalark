import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {fingerprint} from '../src/core/hash';

// The same normalization the apps use; the reference that iOS and Android pin to as well.
const ref = (server: string, user: string) =>
  createHash('sha256').update(server.trim().toLowerCase().replace(/\/+$/, '') + '\n' + user.trim()).digest('hex').slice(0, 32);

test('fingerprint matches the shared reference vectors', () => {
  assert.equal(fingerprint('http://Example.com:8080/', 'Bob'), '1a00f0f9f9d800016fe6f140b802a7ac');
  assert.equal(fingerprint('example.com:8080', 'alice'), '02dc83635a51600c253835397b65fc17');
  assert.equal(fingerprint('HTTP://Host.TV:80', 'User Name'), '02e07bf7262226b06ff054e0f520861e');
  assert.equal(fingerprint('', ''), '01ba4719c80b6fe911b091a7c05124b6');
});

test('the pure-JS sha256 agrees with node crypto across tricky inputs', () => {
  for (const [s, u] of [['x', 'y'], ['  Padded.Host/  ', '  Bob  '], ['zedÜ', 'náme'], ['a'.repeat(200), 'b'.repeat(50)], ['café.tv', '🎬user'], ['trailing///', 'u']])
    assert.equal(fingerprint(s, u), ref(s, u), JSON.stringify([s, u]));
});
