import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/library_anime.dart';

void main() {
  const base = {
    'external': 'tv:12',
    'title': '示例',
    'year': '2025',
    'genres': ['动画'],
  };
  final bgm = AnimeInfo.bangumi({
    'type': 2,
    'id': 19,
    'platform': 'TV',
    'name_cn': '示例',
    'name': '原题',
    'date': '2025-01-04',
    'summary': '中文简介',
  })!;
  final ani = AnimeInfo.anilist({
    'type': 'ANIME',
    'id': 77,
    'format': 'TV',
    'title': {'native': '原题', 'english': 'Example'},
    'startDate': {'year': 2025},
    'description': '<br>Story',
    'countryOfOrigin': 'JP',
    'genres': ['Drama'],
  })!;
  test('链接只提取对应平台动画编号，拒绝非作品路径及伪装域名', () {
    expect(animeId(AnimeSite.bangumi, 'https://bgm.tv/subject/19'), 19);
    expect(
      animeId(AnimeSite.anilist, 'https://anilist.co/anime/77/Example/'),
      77,
    );
    expect(animeId(AnimeSite.anilist, '77'), 77);
    for (final link in [
      'https://anilist.co.evil.test/anime/7',
      'https://bgm.tv/subject/7',
      'https://anilist.co/manga/7',
      'https://anilist.co:8080/anime/7',
      '0',
    ]) {
      expect(() => animeId(AnimeSite.anilist, link), throwsFormatException);
    }
  });
  test('跨站只填空值，保留主编号，不上传别名或站点编号', () {
    expect(mergeAnime(base, [ani, bgm]), {
      ...base,
      'overview': '中文简介',
      'countries': ['JP'],
    });
    expect(
      mergeAnime({...base, 'overview': '已有'}, [ani, bgm])['overview'],
      '已有',
    );
    expect(
      mergeAnime({'title': '示例', 'external': 'tv:1'}, [ani])['overview'],
      'Story',
    );
  });
  test('仅唯一、同名同年同类型自动选择，拒绝跨季和同名歧义', () {
    expect(autoAnime(base, [bgm, ani]), [bgm, ani]);
    expect(autoAnime({...base, 'external': 'movie:1'}, [bgm, ani]), isEmpty);
    expect(autoAnime({...base, 'year': ''}, [bgm, ani]), isEmpty);
    expect(autoAnime({...base, 'year': '2024'}, [bgm, ani]), isEmpty);
    final other = AnimeInfo.bangumi({
      'id': 23,
      'type': 2,
      'name': '示例',
      'date': '2025-01-04',
      'platform': 'TV',
    })!;
    expect(autoAnime(base, [bgm, other, ani]), isEmpty);
    expect(autoAnime({...base, 'title': '示例 第二季'}, [bgm, ani]), isEmpty);
    expect(AnimeInfo.bangumi({'id': 1, 'type': 1, 'name': '同名书籍'}), isNull);
    expect(
      AnimeInfo.anilist({
        'id': 1,
        'type': 'MANGA',
        'title': {'native': '同名漫画'},
      }),
      isNull,
    );
  });
}
