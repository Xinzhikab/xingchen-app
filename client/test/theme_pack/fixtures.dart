import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:xingchen/theme_pack/theme_pack_store.dart';

const fields = <String, dynamic>{
  'schemaVersion': 1,
  'id': 'tide',
  'name': '海潮',
  'author': '工作室',
  'mode': 'adaptive',
  'version': '1.0',
  'description': '潮起潮落',
};
Uint8List makeZip({
  Map<String, dynamic> values = const {},
  List<ArchiveFile> extra = const [],
}) {
  final a = Archive()
    ..add(ArchiveFile.string('theme.json', jsonEncode({...fields, ...values})));
  for (final f in extra) {
    a.add(f);
  }
  return ZipEncoder().encodeBytes(a);
}

final indexUrl = Uri.parse('https://example.org/themes/index.json');
Map<String, dynamic> row(List<int> bytes) => {
  ...fields,
  'url': 'tide.zip',
  'size': bytes.length,
  'sha256': sha256.convert(bytes).toString(),
};
ThemeStoreItem item(List<int> bytes) =>
    ThemeStoreItem.fromJson(row(bytes), indexUrl);

// Offline, synthetic 4×4 images with two distinct animation frames.
final slotBitmaps = <String, Uint8List>{
  'gif': base64Decode(
    'R0lGODlhBAAEAIEAAP8AAAAAAAAAAAAAACH/C05FVFNDQVBFMi4wAwEAAAAh+QQACgAAACwAAAAABAAEAAAICQABCBxIsCCAgAAh+QQACgAAACwAAAAABAAEAIEAAP8AAAAAAAAAAAAICQABCBxIsCCAgAA7',
  ),
  'webp': base64Decode(
    'UklGRsQAAABXRUJQVlA4WAoAAAACAAAAAwAAAwAAQU5JTQYAAAAAAAAAAABBTk1GSgAAAAAAAAAAAAMAAAMAAGQAAAJWUDggMgAAADABAJ0BKgQABAABQCYloAADcAD+8ut///mwP/bz/wR6Af//0uD//pcH//S4P/SkAAAAQU5NRkYAAAAAAAAAAAADAAADAABkAAAAVlA4IC4AAAA0AQCdASoEAAQAAAAmJaAAA3AA/vtV4///S4P/+lwf/9Lg/9Lg//rV5Vesq6AA',
  ),
  'png': base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAQAAAAECAYAAACp8Z5+AAAACGFjVEwAAAACAAAAAPONk3AAAAAaZmNUTAAAAAAAAAAEAAAABAAAAAAAAAAAAGQD6AAAvnNQ/AAAABVJREFUeJxj/M/A8J8BCTAxoAHCAgCD0QIGApDvWAAAABpmY1RMAAAAAQAAAAQAAAAEAAAAAAAAAAAAZAPoAAAlALooAAAAGWZkQVQAAAACeJxjZGD4/58BCTAxoAHCAgCB0wIGTKM7fwAAAABJRU5ErkJggg==',
  ),
  'static.png': base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAQAAAAECAYAAACp8Z5+AAAAFUlEQVR4nGP8z8DwnwEJMDGgAcICAIPRAgYCkO9YAAAAAElFTkSuQmCC',
  ),
};
