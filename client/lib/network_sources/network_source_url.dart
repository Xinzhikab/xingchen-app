import 'dart:io';
import 'dart:typed_data';

typedef NetworkSourceDnsLookup = Future<List<InternetAddress>> Function(
  String host,
);

/// Syntactic public HTTP(S) validation. Import downloads additionally resolve
/// DNS and pin the validated address before opening a connection.
Uri publicNetworkSourceUri(String value) {
  if (value.isEmpty ||
      value.length > 16384 ||
      RegExp(r'[\s\\\x00-\x1f\x7f]').hasMatch(value)) {
    throw const FormatException('请输入有效的公网 HTTP/HTTPS 地址');
  }
  final uri = Uri.tryParse(value);
  if (uri == null ||
      !{'http', 'https'}.contains(uri.scheme) ||
      !uri.hasAuthority ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.port < 1 ||
      uri.port > 65535) {
    throw const FormatException('仅支持不含账号密码的公网 HTTP/HTTPS 地址');
  }
  final host = uri.host
      .toLowerCase()
      .replaceAll(RegExp(r'^\[|\]$'), '')
      .replaceFirst(RegExp(r'\.$'), '');
  final ip = InternetAddress.tryParse(host);
  if (host == 'localhost' ||
      host.endsWith('.localhost') ||
      host.endsWith('.local') ||
      host.endsWith('.internal') ||
      host.endsWith('.lan') ||
      host.contains('%') ||
      (ip != null && !isPublicNetworkSourceAddress(ip)) ||
      (ip == null &&
          (!host.contains('.') ||
              RegExp(
                r'^(?:0x[0-9a-f]+|[0-9]+)(?:\.(?:0x[0-9a-f]+|[0-9]+))*$',
                caseSensitive: false,
              ).hasMatch(host)))) {
    throw const FormatException('不允许使用 localhost 或内网、私有 IP 地址');
  }
  return uri;
}

bool isPublicNetworkSourceAddress(InternetAddress address) {
  final b = address.rawAddress;
  if (b.length == 16) {
    if (b.take(10).every((v) => v == 0) && b[10] == 255 && b[11] == 255) {
      return isPublicNetworkSourceAddress(
        InternetAddress.fromRawAddress(Uint8List.fromList(b.sublist(12))),
      );
    }
    return b[0] & 0xe0 == 0x20 &&
        !(b[0] == 0x20 && b[1] == 0x02) &&
        !(b[0] == 0x20 &&
            b[1] == 0x01 &&
            (b[2] < 2 || (b[2] == 0x0d && b[3] == 0xb8)));
  }
  return !(b[0] == 0 ||
      b[0] == 10 ||
      b[0] == 127 ||
      b[0] >= 224 ||
      (b[0] == 100 && b[1] >= 64 && b[1] <= 127) ||
      (b[0] == 169 && b[1] == 254) ||
      (b[0] == 172 && b[1] >= 16 && b[1] <= 31) ||
      (b[0] == 192 &&
          (b[1] == 168 || (b[1] == 0 && (b[2] == 0 || b[2] == 2)))) ||
      (b[0] == 198 &&
          (b[1] == 18 || b[1] == 19 || (b[1] == 51 && b[2] == 100))) ||
      (b[0] == 203 && b[1] == 0 && b[2] == 113));
}

/// Standard TUN FakeIP pools. Never use this to validate a literal IP URL.
bool isVpnFakeIpAddress(InternetAddress address) {
  final b = address.rawAddress;
  if (b.length == 16) {
    if (b.take(10).every((v) => v == 0) && b[10] == 255 && b[11] == 255) {
      return isVpnFakeIpAddress(
        InternetAddress.fromRawAddress(Uint8List.fromList(b.sublist(12))),
      );
    }
    return b[0] == 0xfc && (b[1] & 0xc0) == 0;
  }
  return b[0] == 198 && (b[1] == 18 || b[1] == 19);
}

/// Only for DNS results of a domain already accepted by publicNetworkSourceUri.
bool isAllowedResolvedNetworkSourceAddress(InternetAddress address) =>
    isPublicNetworkSourceAddress(address) || isVpnFakeIpAddress(address);
