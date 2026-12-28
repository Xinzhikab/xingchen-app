'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const {providerDirect} = require('../src/source-v2/provider-direct');
const allowed = ['https://dl-c-zb-u.drive.quark.cn'];
const alternate = 'https://dl-test-2.drive.quark.cn';
function resolve(origin, origins = allowed, path = '/video.mp4') {
  return providerDirect(origins, {raw_url: origin + path}, {}, 0, value => new URL(value));
}
test('configured endpoint and rotating Quark download node', () => {
  for (const origin of [...allowed, alternate]) {
    const result = resolve(origin);
    assert.equal(result.mode, 'provider-direct');
    assert.equal(result.url, origin + '/video.mp4');
  }
});
test('other deployments retain exact-origin policy', () => {
  assert.throws(() => resolve(alternate, ['https://media.example.org']), {directFailureReason: 'ORIGIN_NOT_ALLOWED'});
});
test('only a single HTTPS download label on the default port', () => {
  for (const origin of ['http://dl-test.drive.quark.cn', alternate + ':8443', alternate + '.example.org',
      'https://dl-test.sub.drive.quark.cn','https://api.drive.quark.cn','https://dl-test.quark.cn']) {
    assert.throws(() => resolve(origin), {directFailureReason: 'ORIGIN_NOT_ALLOWED'});
  }
});
test('path and query protections still apply', () => {
  assert.throws(() => resolve(alternate, allowed, '/'), {directFailureReason:'ROOT_PATH'});
  assert.throws(() => resolve(alternate, allowed, '/v?cookie=fixture'), {directFailureReason:'SENSITIVE_QUERY_PRESENT'});
});
test('rejection diagnostics never change policy or log grants', t => {
  const lines = [];
  t.mock.method(console, 'info', line => lines.push(JSON.parse(line)));
  function reject(host, at, origins = allowed) {
    const raw_url = 'https://' + host + '/private/file.mp4?sig=fixture';
    assert.throws(() => providerDirect(origins, {raw_url}, {sample:'withheld'}, at, v => new URL(v)),
      {message:'OPENLIST_DIRECT_UNVERIFIED',directFailureReason:'ORIGIN_NOT_ALLOWED'});
  }
  reject('cache.drive.quark.cn', 60001, ['https://media.example.org']);
  assert.deepEqual(lines, []);
  reject('cache.drive.quark.cn', 60001);
  reject('cache2.drive.quark.cn', 60002);
  reject('dl-test.drive.quark.cn:8080', 120001);
  reject('cache.drive.quark.cn.invalid', 180001);
  reject('withheld.drive.quark.cn', 240001);
  reject('user@cache.drive.quark.cn', 300001);
  const report = (node, nonDefaultPort = false) => ({event:'quark_origin_rejected',node,nonDefaultPort});
  assert.deepEqual(lines, [
    report('cache.drive.quark.cn'), report('dl-test.drive.quark.cn', true),
    report('unknown'), report('unknown'), report('unknown')
  ]);
  t.mock.method(console, 'info', () => { throw new Error('synthetic logging failure'); });
  reject('cache.drive.quark.cn', 360001);
});
