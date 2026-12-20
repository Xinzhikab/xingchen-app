import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/screens/library_naming.dart';

void main() {
  test('生成的多季路径可被扫描，错季和未知目录定位到具体层级', () {
    final names = libraryNames(
      'AS',
      '23',
      '示例',
      season: 2,
      first: 9,
      last: 11,
      tag: '国语',
    );
    final base = '星辰影库/[分类] 动画/${names.first}/${names[1]}';
    for (final file in names.skip(2)) {
      expect(checkLibraryPath('$base/$file.mkv'), contains('编号 23'));
    }
    expect(checkLibraryPath('$base/S01E01.mp4'), contains('第 4 层'));
    expect(checkLibraryPath('其他/[M][1].mp4'), contains('第 1 层'));
    expect(checkLibraryPath('[M][1] 电影.mp4'), contains('编号 1'));
    expect(checkLibraryPath('[TV][2]/S01E00.mp4'), contains('第 2 层'));
  });
  test('生成季目录、跨十集和版本标签', () {
    expect(
      libraryNames(
        'TVS',
        'https://www.themoviedb.org/tv/1399-example',
        '',
        season: 2,
        first: 9,
        last: 11,
        tag: '国语',
      ),
      ['[TVS][1399]', 'S02', 'S02E09[国语]', 'S02E10[国语]', 'S02E11[国语]'],
    );
    expect(libraryNames('M', '157336', '星际穿越'), ['[M][157336] 星际穿越']);
  });
  test('拒绝路径注入、错误链接和反向区间', () {
    for (final id in [
      '0',
      'https://example.com/movie/3',
      'https://www.themoviedb.org/tv/4',
    ]) {
      expect(() => libraryNames('M', id, ''), throwsFormatException);
    }
    expect(() => libraryNames('TV', '1', '../'), throwsFormatException);
    expect(
      () => libraryNames('AS', '1', '', first: 3, last: 2),
      throwsFormatException,
    );
  });
}
