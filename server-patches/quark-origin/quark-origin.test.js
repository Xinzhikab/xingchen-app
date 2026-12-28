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

const pdsHost = 'dl-c-zb.pds.quark.cn';
const pds = 'https://' + pdsHost;
test('only the observed PDS node inherits the Quark deployment opt-in', () => {
  for (const origin of [pds, pds + ':443', pds.toUpperCase()]) {
    assert.equal(resolve(origin).mode, 'provider-direct');
  }
  for (const scope of [[alternate], providerOrigins({baseUrl:pds}, allowed)]) {
    assert.throws(() => resolve(pds, scope), {directFailureReason:'ORIGIN_NOT_ALLOWED'});
  }
});

const listConfig = {baseUrl:'https://' + 'list.example.org'};
test('explicit PDS entries cannot bypass the Quark opt-in or authority checks', () => {
  const only = providerOrigins(listConfig, [pds]);
  const both = providerOrigins(listConfig, [...allowed, pds, pds + ':8443']);
  const deny = (origin, scope) => assert.throws(() => resolve(origin, scope),
    {directFailureReason:'ORIGIN_NOT_ALLOWED'});
  deny(pds, only);
  assert.equal(resolve(pds + ':443', both).mode, 'provider-direct');
  for (const host of ['user@' + pdsHost, '@' + pdsHost, '%64' + pdsHost.slice(1),
      pdsHost.replace('.', '\u3002'), pdsHost + ':', pdsHost + ':0443', pdsHost + ':8443']) {
    deny('https://' + host, both);
  }
  for (const origin of [pds + '.', 'https://' + 'other.pds.quark.cn', 'https://' + 'extra.' + pdsHost]) {
    deny(origin, providerOrigins(listConfig, [...allowed, origin]));
  }
  for (const host of ['127.0.0.1','[::1]','user@' + pdsHost,'%64' + pdsHost.slice(1)]) {
    assert.throws(() => providerOrigins(listConfig, ['https://' + host]), {code:'INVALID_CONFIG'});
  }
  const other = 'https://' + 'media.example.org:8443';
  assert.equal(resolve(other, providerOrigins(listConfig, [other])).mode, 'provider-direct');
});

test('PDS audit distinguishes automatic and explicit grants from redacted denials', t => {
  const logs = [];
  t.mock.method(console, 'info', line => logs.push(JSON.parse(line)));
  const both = providerOrigins(listConfig, [...allowed, pds]);
  const check = (scope, origin, now) => providerDirect(scope, {raw_url:origin + '/sample?q=x'},
    {}, now, s => new URL(s));
  assert.equal(check(allowed, pds, 3000000).mode, 'provider-direct');
  assert.equal(check(both, pds, 3000001).mode, 'provider-direct');
  assert.deepEqual(logs.splice(0), [
    {event:'quark_direct_validated',route:'rotating'},
    {event:'quark_direct_validated',route:'configured'}
  ]);
  const reject = (origin, now) => assert.throws(() => check(both, origin, now),
    {directFailureReason:'ORIGIN_NOT_ALLOWED'});
  reject('https://' + '%64' + pdsHost.slice(1), 3000002);
  reject(pds + ':8443', 3000003);
  reject(pds + ':8443', 3060002);
  assert.deepEqual(logs, [
    {event:'quark_origin_rejected',family:'quark',node:'unknown',nonDefaultPort:false},
    {event:'quark_origin_rejected',family:'quark',node:'unknown',nonDefaultPort:true}
  ]);
});

test('encoded path credentials fail before a success audit', t => {
  const logs = [];
  t.mock.method(console, 'info', line => logs.push(line));
  const both = providerOrigins(listConfig, [...allowed, pds]);
  for (const scope of [allowed, both]) {
    for (const encoded of ['%77ithheld','wi%74hh%65ld','%77%69%74%68%68%65%6C%64']) {
      assert.throws(() => providerDirect(scope, {raw_url:pds + '/' + encoded},
        {sample:'withheld'}, 0, s => new URL(s)), {directFailureReason:'CREDENTIAL_VALUE_PRESENT'});
    }
  }
  assert.deepEqual(logs, []);
});

test('reject unobserved PDS nodes, ambiguous authorities and unrelated origins', () => {
  for (const host of [
    'pds.quark.cn', 'dl-other.pds.quark.cn', 'dl-c-zb-u.pds.quark.cn',
    'extra.' + pdsHost, 'dl-c-zb.extra.pds.quark.cn', pdsHost + '.invalid',
    'dl-c-zb.pds.fakequark.cn', 'dl-c-zb.pds.uc.cn', '127.0.0.1', '[::1]',
    'user@' + pdsHost, '@' + pdsHost, pdsHost + '@example.org', pdsHost + '.',
    pdsHost + ':80', pdsHost + ':8443', pdsHost + ':', pdsHost + ':0443',
    '%64' + pdsHost.slice(1), pdsHost.replace('.', '\u3002')
  ]) {
    assert.throws(() => resolve('https://' + host), {directFailureReason:'ORIGIN_NOT_ALLOWED'});
  }
  assert.throws(() => resolve('http://' + pdsHost), {directFailureReason:'ORIGIN_NOT_ALLOWED'});
});

test('PDS keeps path, sensitive query, embedded credential and header checks', () => {
  assert.throws(() => resolve(pds, allowed, '/'), {directFailureReason:'ROOT_PATH'});
  for (const key of ['Authorization', 'coo%6bie', 'access_token', 'refresh_token', 'PASSWORD']) {
    assert.throws(() => resolve(pds, allowed, '/v?' + key + '=x'),
      {directFailureReason:'SENSITIVE_QUERY_PRESENT'});
  }
  const check = data => providerDirect(allowed, data, {sample:'withheld'}, 0, s => new URL(s));
  for (const suffix of ['/withheld', '/v?q=%77ithheld']) {
    assert.throws(() => check({raw_url:pds + suffix}), {directFailureReason:'CREDENTIAL_VALUE_PRESENT'});
  }
  assert.throws(() => check({raw_url:pds + '/v', header:{extra:'x'}}),
    {code:'OPENLIST_DIRECT_UNAVAILABLE'});
});

test('managed PDS resolution uses only metadata and the real URL validator', async () => {
  const {createRoomSources} = require('../src/source-v2');
  const baseUrl = 'https://' + 'list.example.org';
  const calls = [];
  let candidate;
  const api = createRoomSources({
    authorize: (_, roomId) => ({roomId, memberId:'member', roomGeneration:'epoch',
      generation:1, guest:false, active:true}),
    credentials:{get(){}, set(){}},
    openlist:{baseUrl, rootPrefix:'/root', rules:[{base:baseUrl}], providerOrigins:allowed},
    drivePairing:{adminToken:() => 'synthetic-management'},
    drives:{
      readToken:'synthetic-read', roots:() => [{path:'/root'}],
      files:() => [{id:'file', work:'work', title:'title', path:'/root/sample.mp4'}]
    },
    transport:{
      lookup:async () => [{address:'93.184.216.34'}],
      send:async ({method,url}) => {
        const u = new URL(url);
        assert.equal(u.origin, baseUrl);
        assert.equal(method, 'POST');
        calls.push(u.pathname);
        const data = u.pathname === '/api/fs/get'
          ? {is_dir:false,raw_url:baseUrl} : {url:candidate};
        return {status:200,body:Buffer.from(JSON.stringify({code:200,data}))};
      }
    }
  });
  const request = () => api.resolve({}, 'ROOM', 'file');
  candidate = pds + '/v';
  assert.equal((await request()).mode, 'provider-direct');
  assert.deepEqual(calls, ['/api/fs/get','/api/fs/link']);
  candidate = pds + '/%73ynthetic-read';
  await assert.rejects(request(), {directFailureReason:'CREDENTIAL_VALUE_PRESENT'});
  candidate = pds + '/synthetic-%6Danagement';
  await assert.rejects(request(), {directFailureReason:'CREDENTIAL_VALUE_PRESENT'});
  for (const suffix of ['/invalid%','/a%2fb','/a%5Cb','/a%2eb','/v#fragment','/a\\b']) {
    candidate = pds + suffix;
    await assert.rejects(request(), {directFailureReason:'URL_STRUCTURE'});
  }
});
