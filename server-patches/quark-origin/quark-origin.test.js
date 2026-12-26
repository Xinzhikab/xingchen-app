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
