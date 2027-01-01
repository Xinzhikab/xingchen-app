import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xingchen/network_sources/network_source_url.dart';

void main() {
  for (final ip in [
    '198.18.0.0',
    '198.18.0.1',
    '198.19.255.255',
    '::ffff:198.18.0.1',
    '::ffff:198.19.1.2',
    'fc00::',
    'fc00::1',
    'fc3f:ffff:ffff:ffff:ffff:ffff:ffff:ffff',
  ]) {
    test('FakeIP 只放行 DNS，字面量保持拒绝 $ip', () {
      final address = InternetAddress(ip);
      expect(isVpnFakeIpAddress(address), isTrue);
      expect(isPublicNetworkSourceAddress(address), isFalse);
      expect(isAllowedResolvedNetworkSourceAddress(address), isTrue);
      final host = address.type == InternetAddressType.IPv6 ? '[$ip]' : ip;
      expect(
        () => publicNetworkSourceUri('https://$host/a.m3u8'),
        throwsFormatException,
      );
    });
  }
  for (final ip in [
    '198.17.255.255',
    '198.20.0.0',
    'fbff:ffff::1',
    'fc40::1',
    'fd00::1',
    '::ffff:10.0.0.1',
    '127.0.0.1',
    '10.0.0.1',
    '172.16.0.1',
    '192.168.1.1',
    '169.254.169.254',
    '100.64.0.1',
    '0.0.0.1',
    '::1',
    'fe80::1',
  ]) {
    test('FakeIP 判定不扩散至池外 $ip', () {
      expect(isVpnFakeIpAddress(InternetAddress(ip)), isFalse);
    });
  }
}
