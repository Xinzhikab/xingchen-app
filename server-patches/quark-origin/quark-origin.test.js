'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const {providerDirect, providerOrigins} = require('../src/source-v2/provider-direct');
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
  const report = (node, nonDefaultPort = false, family = 'quark-drive') =>
    ({event:'quark_origin_rejected',node,nonDefaultPort,family});
  assert.deepEqual(lines, [
    report('cache.drive.quark.cn'), report('dl-test.drive.quark.cn', true),
    report('unknown', false, 'other'), report('unknown', false, 'redacted'),
    report('unknown', false, 'redacted')
  ]);
  t.mock.method(console, 'info', () => { throw new Error('synthetic logging failure'); });
  reject('cache.drive.quark.cn', 360001);
});
test('classify rejected direct links without disclosing hosts or changing policy', t => {
  const logs = [];
  t.mock.method(console, 'info', line => logs.push(JSON.parse(line)));
  const origins = providerOrigins({baseUrl:'https://list.example.org'}, allowed);
  const other = providerOrigins({baseUrl:'https://other.example.org'}, allowed);
  assert.deepEqual(origins, allowed);
  let at = 1000000;
  for (const [host,family,scope=origins] of [
    ['list.example.org','openlist'], ['list.example.org','other',other],
    ['edge.cdn.drive.quark.cn','quark-drive'], ['edge.cdn.quark.cn','quark'],
    ['edge.drive.uc.cn','uc-drive'], ['edge.uc.cn','uc'],
    ['edge.aliyuncs.com','aliyuncs'], ['edge.alicdn.com','alicdn'],
    ['192.0.2.1','ip'], ['[2001:db8::1]','ip'],
    ['edge.drive.uc.cn.example.org','other'], ['fakequark.cn','other']
  ]) {
    const raw_url = 'https://' + host + '/private/video?sig=fixture';
    at += 60001;
    assert.throws(() => providerDirect(scope,{raw_url},{},at,v => new URL(v)),
      {directFailureReason:'ORIGIN_NOT_ALLOWED'});
    assert.deepEqual(logs.pop(), {event:'quark_origin_rejected', family,
      node:'unknown', nonDefaultPort:false});
  }
  assert.equal(logs.length, 0);
});
