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
